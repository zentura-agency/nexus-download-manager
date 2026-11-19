import Foundation
import Network
import os

/// A small, deterministic HTTP/1.1 server bound to `127.0.0.1` for integration tests.
///
/// - Listens on an ephemeral port (``port`` / ``baseURL`` are valid after ``start()``).
/// - Supports keep-alive and many concurrent connections (each connection is served by its own task).
/// - Resources are registered per path with ``ResourceOptions`` that simulate real-world server
///   behavior: range support (and servers that ignore ranges), validators (ETag/Last-Modified)
///   with correct `If-Range` semantics, throttling, mid-body connection drops, scripted error
///   statuses, redirects, required headers, and server-side content changes.
/// - Every request is recorded per path for assertions (``requests(for:)``).
///
/// Usage:
/// ```swift
/// let server = LocalHTTPServer()
/// try await server.start()
/// server.register(path: "/file.bin", data: payload, options: .init(etag: "\"v1\""))
/// let url = server.url(for: "/file.bin")
/// defer { server.stop() }
/// ```
public final class LocalHTTPServer: Sendable {
    /// Behavior of one registered resource.
    public struct ResourceOptions: Sendable, Hashable {
        /// Honor `Range` requests with 206 responses and advertise `Accept-Ranges: bytes`.
        public var supportsRanges: Bool
        /// Strong (`"v1"`) or weak (`W/"v1"`) entity tag, including quotes.
        public var etag: String?
        /// HTTP-date sent as `Last-Modified`.
        public var lastModified: String?
        public var contentType: String?
        public var contentDisposition: String?
        /// Per-connection throughput cap for the body (nil = unthrottled).
        public var bytesPerSecond: Int?
        /// When set together with `failureCount`, the next `failureCount` body transfers are cut
        /// after this many body bytes by abruptly closing the connection.
        public var failAfterBytes: Int?
        public var failureCount: Int
        /// Statuses returned (with an empty body) by the first requests, e.g. `[503, 503]`.
        public var statusSequence: [Int]
        /// `Retry-After` value sent with scripted error statuses.
        public var retryAfter: String?
        /// Answer range requests with `200` and the full body while still claiming
        /// `Accept-Ranges: bytes` (a misbehaving server).
        public var ignoreRange: Bool
        /// When false, `HEAD` is answered with `405 Method Not Allowed`.
        public var headAllowed: Bool
        /// Redirect target (absolute URL string or absolute path); answered with `redirectStatus`.
        public var redirectTo: String?
        public var redirectStatus: Int
        /// Header that must be present with exactly this value, otherwise `401`.
        public var requiredHeader: HTTPHeaderRequirement?
        /// Additional response headers.
        public var extraHeaders: [String: String]

        public init(
            supportsRanges: Bool = true,
            etag: String? = nil,
            lastModified: String? = nil,
            contentType: String? = "application/octet-stream",
            contentDisposition: String? = nil,
            bytesPerSecond: Int? = nil,
            failAfterBytes: Int? = nil,
            failureCount: Int = 0,
            statusSequence: [Int] = [],
            retryAfter: String? = nil,
            ignoreRange: Bool = false,
            headAllowed: Bool = true,
            redirectTo: String? = nil,
            redirectStatus: Int = 302,
            requiredHeader: HTTPHeaderRequirement? = nil,
            extraHeaders: [String: String] = [:]
        ) {
            self.supportsRanges = supportsRanges
            self.etag = etag
            self.lastModified = lastModified
            self.contentType = contentType
            self.contentDisposition = contentDisposition
            self.bytesPerSecond = bytesPerSecond
            self.failAfterBytes = failAfterBytes
            self.failureCount = failureCount
            self.statusSequence = statusSequence
            self.retryAfter = retryAfter
            self.ignoreRange = ignoreRange
            self.headAllowed = headAllowed
            self.redirectTo = redirectTo
            self.redirectStatus = redirectStatus
            self.requiredHeader = requiredHeader
            self.extraHeaders = extraHeaders
        }
    }

    /// A required request header (name matched case-insensitively, value exactly).
    public struct HTTPHeaderRequirement: Sendable, Hashable {
        public var name: String
        public var value: String
        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    /// One recorded request.
    public struct RequestRecord: Sendable, Hashable {
        public let method: String
        public let path: String
        /// Raw `Range` header, if any.
        public let range: String?
        /// Raw `If-Range` header, if any.
        public let ifRange: String?
        /// All request headers keyed by lowercased name.
        public let headers: [String: String]
        /// Status code the server answered with.
        public let status: Int
    }

    struct Resource: Sendable {
        var data: Data
        var options: ResourceOptions
        var remainingFailures: Int
        var pendingStatuses: [Int]
    }

    struct State: Sendable {
        var resources: [String: Resource] = [:]
        var log: [String: [RequestRecord]] = [:]
        var port: UInt16 = 0
        var listener: NWListener?
        var connections: [ObjectIdentifier: NWConnection] = [:]
        var activeConnections = 0
        var maxActiveConnections = 0
        var stopped = false
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    let queue = DispatchQueue(label: "nexus.test.http-server", attributes: .concurrent)

    public init() {}

    deinit {
        stop()
    }

    // MARK: Lifecycle

    /// Starts listening on `127.0.0.1` with an ephemeral port.
    public func start() async throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { cont.resume() }
                case .failed(let error), .waiting(let error):
                    if once.claim() { cont.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { cont.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        let port = listener.port?.rawValue ?? 0
        state.withLock {
            $0.listener = listener
            $0.port = port
        }
    }

    /// Stops listening and closes all open connections.
    public func stop() {
        let (listener, connections) = state.withLock { s -> (NWListener?, [NWConnection]) in
            s.stopped = true
            let l = s.listener
            s.listener = nil
            let c = Array(s.connections.values)
            s.connections.removeAll()
            s.activeConnections = 0
            return (l, c)
        }
        listener?.cancel()
        for c in connections { c.cancel() }
    }

    /// Bound port (0 before ``start()``).
    public var port: UInt16 { state.withLock { $0.port } }

    /// `http://127.0.0.1:<port>`.
    public var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)") ?? URL(fileURLWithPath: "/")
    }

    /// Absolute URL for `path` on this server. `host` may be `localhost` to simulate a
    /// different host name for the same server (cross-host redirect tests).
    public func url(for path: String, host: String = "127.0.0.1") -> URL {
        let p = path.hasPrefix("/") ? path : "/" + path
        return URL(string: "http://\(host):\(port)\(p)") ?? baseURL
    }

    // MARK: Resources

    /// Registers (or replaces) a resource.
    public func register(path: String, data: Data, options: ResourceOptions = ResourceOptions()) {
        let resource = Resource(data: data, options: options, remainingFailures: options.failureCount,
                                pendingStatuses: options.statusSequence)
        state.withLock { $0.resources[normalized(path)] = resource }
    }

    /// Simulates a server-side change of the content (and validators) of an existing resource.
    public func replaceResource(path: String, data: Data, etag: String?, lastModified: String? = nil) {
        state.withLock { s in
            let key = normalized(path)
            guard var r = s.resources[key] else { return }
            r.data = data
            r.options.etag = etag
            if let lastModified { r.options.lastModified = lastModified }
            s.resources[key] = r
        }
    }

    /// Removes a resource (subsequent requests get 404).
    public func unregister(path: String) {
        _ = state.withLock { $0.resources.removeValue(forKey: normalized(path)) }
    }

    // MARK: Request log

    /// Requests received for `path`, oldest first.
    public func requests(for path: String) -> [RequestRecord] {
        state.withLock { $0.log[normalized(path)] ?? [] }
    }

    /// All recorded requests for every path.
    public func allRequests() -> [RequestRecord] {
        state.withLock { $0.log.values.flatMap { $0 } }
    }

    public func clearLog() {
        state.withLock { $0.log.removeAll() }
    }

    /// Highest number of simultaneously open connections observed.
    public var maxConcurrentConnections: Int { state.withLock { $0.maxActiveConnections } }

    /// Currently open connections.
    public var activeConnections: Int { state.withLock { $0.activeConnections } }

    func normalized(_ path: String) -> String {
        path.hasPrefix("/") ? path : "/" + path
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        let accepted = state.withLock { s -> Bool in
            guard !s.stopped else { return false }
            s.connections[id] = connection
            s.activeConnections += 1
            s.maxActiveConnections = max(s.maxActiveConnections, s.activeConnections)
            return true
        }
        guard accepted else {
            connection.cancel()
            return
        }
        let io = AsyncNWConnection(connection: connection,
                                   queue: DispatchQueue(label: "nexus.test.http-server.conn"))
        Task { [weak self] in
            await self?.serve(io)
            io.cancel()
            self?.state.withLock { s in
                if s.connections.removeValue(forKey: id) != nil { s.activeConnections -= 1 }
            }
        }
    }
}
