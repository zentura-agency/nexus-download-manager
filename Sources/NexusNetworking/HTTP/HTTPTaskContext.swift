import Foundation
import NexusCore

/// Mutable per-task state shared between the URLSession delegate (producer side) and the
/// ``HTTPByteStream`` handed to the caller. All access is serialized by an `NSLock`.
final class HTTPTaskContext: @unchecked Sendable {
    let spec: HTTPRequestSpec
    let redirectPolicy: HTTPRedirectPolicy
    let producer: ChunkProducer
    let originalURL: URL
    /// `Authorization`/`Cookie` of the original request (restored on same-host redirects).
    private var credentialHeaders: [String: String] = [:]

    private let lock = NSLock()
    private var response: HTTPURLResponse?
    private var completion: Result<Void, NexusError>?
    private var rejection: NexusError?
    private var responseWaiters: [CheckedContinuation<HTTPURLResponse, any Error>] = []
    private var currentURL: URL
    private var redirectCount = 0

    init(spec: HTTPRequestSpec, redirectPolicy: HTTPRedirectPolicy, producer: ChunkProducer) {
        self.spec = spec
        self.redirectPolicy = redirectPolicy
        self.producer = producer
        self.originalURL = spec.url
        self.currentURL = spec.url
    }

    /// URL of the latest hop (the final URL once the response arrived).
    var finalURL: URL {
        lock.lock()
        defer { lock.unlock() }
        return response?.url ?? currentURL
    }

    var redirects: Int {
        lock.lock()
        defer { lock.unlock() }
        return redirectCount
    }

    /// Whether credentials may be supplied for an authentication challenge from `host`.
    func mayAuthenticate(host: String) -> Bool {
        host.lowercased() == (originalURL.host?.lowercased() ?? "")
    }

    /// Records the credential headers of the request actually sent (call before resuming the task).
    func setOriginalRequest(_ request: URLRequest) {
        lock.lock()
        credentialHeaders = HTTPRedirectPolicy.credentialHeaders(of: request)
        lock.unlock()
    }

    // MARK: Producer side (delegate queue)

    /// Returns false when the response must be cancelled (a redirect was rejected).
    func didReceive(_ response: HTTPURLResponse) -> Bool {
        lock.lock()
        if rejection != nil {
            lock.unlock()
            return false
        }
        self.response = response
        if let url = response.url { currentURL = url }
        let waiters = responseWaiters
        responseWaiters.removeAll()
        lock.unlock()
        for w in waiters { w.resume(returning: response) }
        return true
    }

    func didReceive(_ data: Data) {
        producer.yield(data)
    }

    func didComplete(error: (any Error)?) {
        lock.lock()
        let failure: NexusError? = rejection ?? error.map { NexusError.wrap($0) }
        completion = failure.map { .failure($0) } ?? .success(())
        let waiters = responseWaiters
        responseWaiters.removeAll()
        let response = self.response
        lock.unlock()

        if let response {
            for w in waiters { w.resume(returning: response) }
        } else {
            let e = failure ?? NexusError.network("connection closed before a response was received", retryable: true)
            for w in waiters { w.resume(throwing: e) }
        }
        producer.finish(throwing: failure)
    }

    /// Applies the redirect policy. Returns the request to follow, or nil (and records the
    /// rejection that will fail the stream).
    func redirect(proposed: URLRequest) -> URLRequest? {
        lock.lock()
        defer { lock.unlock() }
        redirectCount += 1
        do {
            let next = try redirectPolicy.redirectRequest(from: currentURL, originalURL: originalURL,
                                                          proposed: proposed, hop: redirectCount,
                                                          credentialHeaders: credentialHeaders)
            if let url = next.url {
                NexusLog.network.debug("Redirect \(self.redirectCount) to \(URLValidator.redacted(url), privacy: .private)")
                currentURL = url
            }
            return next
        } catch {
            rejection = NexusError.wrap(error)
            NexusLog.network.notice("Redirect rejected: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Immediately fails the transfer (used when the request cannot even be started).
    func fail(_ error: NexusError) {
        lock.lock()
        rejection = error
        lock.unlock()
        didComplete(error: error)
    }

    // MARK: Consumer side

    func awaitResponse() async throws -> HTTPURLResponse {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<HTTPURLResponse, any Error>) in
            lock.lock()
            if let response {
                lock.unlock()
                cont.resume(returning: response)
                return
            }
            if case .failure(let e)? = completion {
                lock.unlock()
                cont.resume(throwing: e)
                return
            }
            if completion != nil {
                lock.unlock()
                cont.resume(throwing: NexusError.network("no response", retryable: true))
                return
            }
            responseWaiters.append(cont)
            lock.unlock()
        }
    }
}
