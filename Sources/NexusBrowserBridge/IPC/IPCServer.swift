import Darwin
import Foundation
import NexusCore

/// Local IPC endpoint used by the native messaging host.
///
/// Listens on a Unix domain socket (default ``AppPaths/ipcSocketURL``). Security model:
/// - the parent directory is created/forced to mode 0700 and the socket file to 0600;
/// - every accepted peer's effective uid (`getpeereid`) must equal ``Configuration/allowedUID``
///   (the app's own uid by default);
/// - frames are 4-byte little-endian length + JSON, at most ``Configuration/maxMessageBytes``;
/// - per-connection read/write/handler timeouts and a bound on concurrent connections.
///
/// Each request payload is passed to the async ``Handler`` and its result is written back
/// as one framed response. A connection may carry several request/response pairs.
public actor IPCServer {
    /// Transforms one request payload into one response payload.
    public typealias Handler = @Sendable (Data) async -> Data

    public struct Configuration: Sendable, Hashable {
        public var socketURL: URL
        public var maxConnections: Int
        public var maxMessageBytes: Int
        /// Maximum time to receive one complete request (also the idle timeout between requests).
        public var readTimeout: TimeInterval
        public var writeTimeout: TimeInterval
        public var handlerTimeout: TimeInterval
        public var maxMessagesPerConnection: Int
        /// Only peers running as this uid are served.
        public var allowedUID: uid_t

        public init(socketURL: URL, maxConnections: Int = 16,
                    maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes,
                    readTimeout: TimeInterval = 10, writeTimeout: TimeInterval = 5,
                    handlerTimeout: TimeInterval = 60, maxMessagesPerConnection: Int = 1000,
                    allowedUID: uid_t = getuid()) {
            self.socketURL = socketURL
            self.maxConnections = max(1, maxConnections)
            self.maxMessageBytes = max(1024, min(maxMessageBytes, BrowserProtocolLimits.maxMessageBytes))
            self.readTimeout = max(0.1, readTimeout)
            self.writeTimeout = max(0.1, writeTimeout)
            self.handlerTimeout = max(0.1, handlerTimeout)
            self.maxMessagesPerConnection = max(1, maxMessagesPerConnection)
            self.allowedUID = allowedUID
        }
    }

    public nonisolated let configuration: Configuration
    private let handler: Handler
    private var listener: IPCListener?

    public init(configuration: Configuration, handler: @escaping Handler) {
        self.configuration = configuration
        self.handler = handler
    }

    deinit {
        // A server released without stop() must not leave its accept thread or socket behind.
        if let listener, !listener.isStopped {
            listener.shutdown()
            unlink(configuration.socketURL.path)
        }
    }

    public var isRunning: Bool { listener.map { !$0.isStopped } ?? false }

    /// Connections currently being served.
    public var activeConnectionCount: Int { listener?.activeConnectionCount ?? 0 }

    /// Peers rejected because their uid did not match.
    public var rejectedPeerCount: Int { listener?.rejectedPeerCount ?? 0 }

    /// Creates the socket and starts accepting connections. Idempotent.
    /// - Throws: ``NexusError/ipc(_:)`` when the path is unusable or another server is listening.
    public func start() throws {
        if let listener, !listener.isStopped { return }
        let path = configuration.socketURL.path
        _ = try UnixSocket.address(for: path)
        try prepareDirectory(configuration.socketURL.deletingLastPathComponent())
        try removeStaleSocket(at: path)

        let fd = try UnixSocket.makeSocket()
        do {
            try UnixSocket.bind(fd, path: path)
            guard chmod(path, 0o600) == 0 else { throw FileDescriptorIO.posixError("chmod") }
            guard listen(fd, 32) == 0 else { throw FileDescriptorIO.posixError("listen") }
            UnixSocket.setNonBlocking(fd, true)
            let core = try IPCListener(listenFD: fd, configuration: configuration, handler: handler)
            listener = core
            core.startAccepting()
            NexusLog.browser.info("IPC server listening")
        } catch {
            close(fd)
            unlink(path)
            throw error
        }
    }

    /// Stops accepting, closes active connections and removes the socket file.
    public func stop() {
        guard let listener else { return }
        listener.shutdown()
        self.listener = nil
        unlink(configuration.socketURL.path)
    }

    private func prepareDirectory(_ dir: URL) throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        } catch {
            throw NexusError.ipc("cannot prepare socket directory: \(error.localizedDescription)")
        }
    }

    /// Removes a socket file left behind by a crashed instance. Refuses to remove
    /// non-socket files or a socket another process is actively serving.
    private func removeStaleSocket(at path: String) throws {
        guard let isSocket = UnixSocket.isSocketFile(path) else { return }
        guard isSocket else { throw NexusError.ipc("a non-socket file exists at the IPC socket path") }
        switch try UnixSocket.connect(path: path, timeout: 0.5) {
        case .connected(let fd):
            close(fd)
            throw NexusError.ipc("another instance is already listening")
        case .unavailable:
            guard unlink(path) == 0 || errno == ENOENT else { throw FileDescriptorIO.posixError("unlink") }
            NexusLog.browser.info("Removed stale IPC socket")
        }
    }
}
