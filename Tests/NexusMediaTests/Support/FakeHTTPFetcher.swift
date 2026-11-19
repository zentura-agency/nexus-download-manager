import Foundation
import NexusCore
import os

/// In-memory `HTTPFetching` (URL → Data). No sockets are opened.
/// Honors `Range: bytes=a-b` (206 + Content-Range) unless a route opts out, counts fetches per URL,
/// can inject failures and per-route delays (cancellable).
final class FakeHTTPFetcher: HTTPFetching {
    struct Route: Sendable {
        var data: Data
        var status: Int = 200
        var mimeType: String?
        var delay: Duration = .zero
        var ignoresRange = false
        /// Number of upcoming requests that fail with `failure`.
        var failuresRemaining = 0
        var failure: NexusError = .network("injected", retryable: false)
    }

    private struct State {
        var routes: [String: Route] = [:]
        var counts: [String: Int] = [:]
        var requests: [(url: String, headers: [HTTPHeader])] = []
        var activeDownloads = 0
        var peakDownloads = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func set(_ url: String, _ data: Data, status: Int = 200, mimeType: String? = nil,
             delay: Duration = .zero, ignoresRange: Bool = false) {
        state.withLock {
            $0.routes[url] = Route(data: data, status: status, mimeType: mimeType, delay: delay, ignoresRange: ignoresRange)
        }
    }

    func set(_ url: String, text: String, mimeType: String? = nil) {
        set(url, Data(text.utf8), mimeType: mimeType)
    }

    func fail(_ url: String, times: Int, with error: NexusError = .network("injected", retryable: false)) {
        state.withLock {
            $0.routes[url]?.failuresRemaining = times
            $0.routes[url]?.failure = error
        }
    }

    /// Injected failures still pending for `url` (tests model "offline" as "failures remain").
    func failuresRemaining(_ url: String) -> Int { state.withLock { $0.routes[url]?.failuresRemaining ?? 0 } }

    func setDelay(_ url: String, _ delay: Duration) {
        state.withLock { $0.routes[url]?.delay = delay }
    }

    /// Highest number of simultaneously running `download` calls.
    var peakConcurrentDownloads: Int { state.withLock { $0.peakDownloads } }

    func count(_ url: String) -> Int { state.withLock { $0.counts[url] ?? 0 } }
    var totalCount: Int { state.withLock { $0.counts.values.reduce(0, +) } }
    func headers(for url: String) -> [HTTPHeader]? {
        state.withLock { s in s.requests.last { $0.url == url }?.headers }
    }

    private func take(_ url: URL, headers: [HTTPHeader]) async throws -> (Route, HTTPURLResponse?) {
        let key = url.absoluteString
        let route: Route? = state.withLock { s in
            s.counts[key, default: 0] += 1
            s.requests.append((key, headers))
            guard var r = s.routes[key] else { return nil }
            if r.failuresRemaining > 0 {
                s.routes[key]?.failuresRemaining -= 1
                r.status = -1
            }
            return r
        }
        guard let route else {
            return (Route(data: Data()), HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:]))
        }
        if route.delay > .zero { try await Task.sleep(for: route.delay) }
        if route.status == -1 { throw route.failure }
        return (route, nil)
    }

    private func response(_ url: URL, status: Int, mimeType: String?, extra: [String: String] = [:]) -> HTTPURLResponse {
        var fields = extra
        if let mimeType { fields["Content-Type"] = mimeType }
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)
            ?? HTTPURLResponse()
    }

    func fetchData(_ url: URL, headers: [HTTPHeader], maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let (route, notFound) = try await take(url, headers: headers)
        if let notFound { return (Data(), notFound) }
        guard route.data.count <= maxBytes else { throw NexusError.network("body exceeds limit", retryable: false) }
        return (route.data, response(url, status: route.status, mimeType: route.mimeType))
    }

    func download(_ url: URL, headers: [HTTPHeader], to destination: URL,
                  progress: (@Sendable (Int64) -> Void)?) async throws -> HTTPURLResponse {
        state.withLock {
            $0.activeDownloads += 1
            $0.peakDownloads = max($0.peakDownloads, $0.activeDownloads)
        }
        defer { state.withLock { $0.activeDownloads -= 1 } }
        let (route, notFound) = try await take(url, headers: headers)
        if let notFound { return notFound }
        var body = route.data
        var status = route.status
        var extra: [String: String] = [:]
        if !route.ignoresRange, let rangeValue = headers.first(where: { $0.name.lowercased() == "range" })?.value,
           rangeValue.hasPrefix("bytes=") {
            let parts = rangeValue.dropFirst(6).split(separator: "-")
            if parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), a <= b, b < body.count {
                body = body.subdata(in: a..<(b + 1))
                status = 206
                extra["Content-Range"] = "bytes \(a)-\(b)/\(route.data.count)"
            } else {
                return response(url, status: 416, mimeType: nil)
            }
        }
        try body.write(to: destination)
        progress?(Int64(body.count))
        return response(url, status: status, mimeType: route.mimeType, extra: extra)
    }
}

/// Temporary directory removed on deinit-free `cleanup()` (call in `defer`).
struct TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("nexus-media-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func cleanup() { try? FileManager.default.removeItem(at: url) }

    func sub(_ name: String) -> URL { url.appendingPathComponent(name) }
}

/// Polls `condition` until true or the timeout elapses.
func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        guard clock.now < deadline else { return }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Thread-safe recorder of progress callbacks.
final class ProgressRecorder: Sendable {
    private let values = OSAllocatedUnfairLock<[(Int64, Int64?)]>(initialState: [])

    var callback: @Sendable (Int64, Int64?) -> Void {
        { [values] done, total in values.withLock { $0.append((done, total)) } }
    }

    var last: (Int64, Int64?)? { values.withLock { $0.last } }
    var all: [(Int64, Int64?)] { values.withLock { $0 } }
}
