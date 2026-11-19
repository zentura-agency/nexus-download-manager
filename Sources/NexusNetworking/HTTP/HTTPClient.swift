import Foundation
import NexusCore

/// HTTP/HTTPS client for the download engine and media handlers.
///
/// Wraps a single delegate-based `URLSession` (see ``HTTPClientConfiguration`` for the session
/// setup: no cache, no cookie/credential storage, proxy, timeouts, ≥ 32 connections per host).
/// The primary API is ``stream(_:bufferLimits:)``: a backpressured byte stream per request,
/// suitable for multi-connection segmented downloads at full speed with bounded memory.
///
/// Redirects are validated hop by hop (``HTTPRedirectPolicy``) and credentials are only ever
/// sent to the original host.
///
/// The client is immutable; when settings change, create a new client and call
/// ``invalidate(cancelTasks:)`` on the old one once its transfers are finished.
public final class HTTPClient: HTTPFetching, Sendable {
    public let configuration: HTTPClientConfiguration
    public let headerManager: HTTPHeaderManager
    let session: URLSession
    let delegate: HTTPSessionDelegate
    /// Separate pool for small requests (probes, manifests). Transfers can fill the per-host
    /// connection limit of `session`; probes queued behind them waited forever (B25).
    let metadataSession: URLSession
    let metadataDelegate: HTTPSessionDelegate

    /// Which connection pool a request uses.
    enum Lane: Sendable { case transfer, metadata }

    public init(configuration: HTTPClientConfiguration = HTTPClientConfiguration()) {
        self.configuration = configuration
        self.headerManager = HTTPHeaderManager(defaultUserAgent: configuration.userAgent)
        let delegate = HTTPSessionDelegate(proxyCredential: configuration.proxy.credential)
        self.delegate = delegate
        let queue = OperationQueue()
        queue.name = "com.nexusdm.http-client.delegate"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        self.session = URLSession(configuration: configuration.makeSessionConfiguration(),
                                  delegate: delegate, delegateQueue: queue)
        let metaDelegate = HTTPSessionDelegate(proxyCredential: configuration.proxy.credential)
        self.metadataDelegate = metaDelegate
        let metaQueue = OperationQueue()
        metaQueue.name = "com.nexusdm.http-client.metadata"
        metaQueue.maxConcurrentOperationCount = 1
        metaQueue.qualityOfService = .userInitiated
        let metaConfig = configuration.makeSessionConfiguration()
        metaConfig.httpMaximumConnectionsPerHost = 4
        self.metadataSession = URLSession(configuration: metaConfig, delegate: metaDelegate, delegateQueue: metaQueue)
    }

    deinit {
        session.finishTasksAndInvalidate()
        metadataSession.finishTasksAndInvalidate()
    }

    /// Invalidates the session. With `cancelTasks`, active transfers fail with
    /// ``NexusError/cancelled``; otherwise they are allowed to finish.
    public func invalidate(cancelTasks: Bool = true) {
        if cancelTasks {
            session.invalidateAndCancel(); metadataSession.invalidateAndCancel()
        } else {
            session.finishTasksAndInvalidate(); metadataSession.finishTasksAndInvalidate()
        }
    }

    /// Number of requests currently in flight.
    public var activeRequestCount: Int { delegate.activeTaskCount + metadataDelegate.activeTaskCount }

    // MARK: Streaming

    /// Starts `spec` and returns its response/body stream. Never throws: invalid URLs and transport
    /// errors surface from ``HTTPByteStream/response()`` and body iteration.
    /// - Parameter bufferLimits: overrides ``HTTPClientConfiguration/bufferLimits``.
    public func stream(_ spec: HTTPRequestSpec, bufferLimits: StreamBufferLimits? = nil) -> HTTPByteStream {
        stream(spec, bufferLimits: bufferLimits, lane: .transfer)
    }

    func stream(_ spec: HTTPRequestSpec, bufferLimits: StreamBufferLimits?, lane: Lane) -> HTTPByteStream {
        let session = lane == .metadata ? metadataSession : self.session
        let delegate = lane == .metadata ? metadataDelegate : self.delegate
        let taskBox = TaskBox()
        let (body, producer) = ByteChunkStream.make(limits: bufferLimits ?? configuration.bufferLimits) { cancelled in
            if cancelled { taskBox.task?.cancel() }
        }
        let policy = HTTPRedirectPolicy(maxRedirects: configuration.maxRedirects,
                                        allowInsecureRedirects: configuration.allowInsecureRedirects)
        let context = HTTPTaskContext(spec: spec, redirectPolicy: policy, producer: producer)

        do {
            try URLValidator.validate(spec.url)
            guard let scheme = spec.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                throw NexusError.unsupportedScheme(spec.url.scheme ?? "")
            }
        } catch {
            context.fail(NexusError.wrap(error))
            return HTTPByteStream(request: spec, body: body, context: context, task: nil)
        }

        let request = headerManager.makeRequest(for: spec, defaultTimeout: configuration.requestTimeout)
        context.setOriginalRequest(request)
        let task = session.dataTask(with: request)
        taskBox.task = task
        producer.gate.setHandlers(pause: { task.suspend() }, resume: { task.resume() })
        delegate.register(context, for: task)
        NexusLog.network.debug("Starting \(spec.description, privacy: .private)")
        task.resume()
        return HTTPByteStream(request: spec, body: body, context: context, task: task)
    }

    // MARK: HTTPFetching

    /// GET returning the whole body (at most `maxBytes`, else ``NexusError/unsupported(_:)``).
    /// Non-2xx statuses throw ``NexusError/httpStatus(_:)``.
    public func fetchData(_ url: URL, headers: [HTTPHeader], maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let transfer = stream(HTTPRequestSpec(url: url, headers: headers), bufferLimits: nil, lane: .metadata)
        do {
            let response = try await transfer.response()
            try HTTPResponseValidator.validateStatus(response.statusCode, rangeRequested: false)
            if let declared = HTTPResponseValidator.contentLength(of: response), declared > Int64(maxBytes) {
                throw NexusError.unsupported("response body exceeds \(maxBytes) bytes")
            }
            let data = try await transfer.body.collect(maxBytes: maxBytes)
            return (data, response)
        } catch {
            transfer.cancel()
            throw NexusError.wrap(error)
        }
    }

    /// GET streaming the body into `destination` (created or truncated). `progress` receives the
    /// cumulative byte count. Throws ``NexusError/sizeMismatch(expected:actual:)`` when the body is
    /// shorter than the announced `Content-Length`.
    public func download(_ url: URL, headers: [HTTPHeader], to destination: URL,
                         progress: (@Sendable (Int64) -> Void)?) async throws -> HTTPURLResponse {
        let transfer = stream(HTTPRequestSpec(url: url, headers: headers))
        do {
            let response = try await transfer.response()
            try HTTPResponseValidator.validateStatus(response.statusCode, rangeRequested: false)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil,
                                                 attributes: [.posixPermissions: 0o644]) else {
                throw NexusError.fileSystem("Cannot create \(destination.path)")
            }
            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }
            var written: Int64 = 0
            for try await chunk in transfer.body {
                try handle.write(contentsOf: chunk)
                written += Int64(chunk.count)
                progress?(written)
            }
            if let expected = HTTPResponseValidator.contentLength(of: response), expected != written {
                throw NexusError.sizeMismatch(expected: expected, actual: written)
            }
            return response
        } catch {
            transfer.cancel()
            throw NexusError.wrap(error)
        }
    }
}

/// Late-bound reference to the data task for the stream's termination handler.
final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _task: URLSessionDataTask?
    var task: URLSessionDataTask? {
        get { lock.lock(); defer { lock.unlock() }; return _task }
        set { lock.lock(); _task = newValue; lock.unlock() }
    }
}
