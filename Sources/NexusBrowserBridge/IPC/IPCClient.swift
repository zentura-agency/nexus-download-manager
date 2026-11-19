import Darwin
import Foundation
import NexusCore

/// Client side of the app IPC socket (used by `nexus-native-host` and tests).
///
/// Each ``sendSync(_:launchIfNeeded:)`` opens a connection, writes one framed request,
/// reads one framed response and closes. When the app is not running and launching is
/// allowed, the app is started (``AppLaunching``) and the connection retried until
/// ``Configuration/launchTimeout``.
public struct IPCClient: Sendable {
    /// Environment variable overriding the socket path (tests, development).
    public static let socketEnvironmentKey = "NEXUS_IPC_SOCKET"

    public struct Configuration: Sendable, Hashable {
        public var socketURL: URL
        public var connectTimeout: TimeInterval
        public var responseTimeout: TimeInterval
        /// Total time to wait for the app to come up after launching it.
        public var launchTimeout: TimeInterval
        public var retryInterval: TimeInterval
        public var maxMessageBytes: Int

        public init(socketURL: URL, connectTimeout: TimeInterval = 2, responseTimeout: TimeInterval = 30,
                    launchTimeout: TimeInterval = 15, retryInterval: TimeInterval = 0.25,
                    maxMessageBytes: Int = BrowserProtocolLimits.maxMessageBytes) {
            self.socketURL = socketURL
            self.connectTimeout = max(0.05, connectTimeout)
            self.responseTimeout = max(0.1, responseTimeout)
            self.launchTimeout = max(0, launchTimeout)
            self.retryInterval = max(0.01, retryInterval)
            self.maxMessageBytes = maxMessageBytes
        }
    }

    public let configuration: Configuration
    private let launcher: (any AppLaunching)?

    /// - Parameter launcher: used to start the app when it is not reachable; nil disables launching.
    public init(configuration: Configuration, launcher: (any AppLaunching)? = SystemAppLauncher()) {
        self.configuration = configuration
        self.launcher = launcher
    }

    /// Socket location: `NEXUS_IPC_SOCKET` when set, else ``AppPaths/ipcSocketURL`` of the current user.
    public static func defaultSocketURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment[socketEnvironmentKey], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        return AppPaths.current(environment: environment).ipcSocketURL
    }

    /// Sends one request and returns the response payload (blocking; call off the main thread
    /// in GUI processes — the async ``send(_:launchIfNeeded:)`` does that for you).
    /// - Throws: ``NexusError/ipc(_:)`` when the app is unreachable, ``NexusError/timeout``.
    public func sendSync(_ request: Data, launchIfNeeded: Bool) throws -> Data {
        let fd = try connectWithRetry(launchIfNeeded: launchIfNeeded)
        defer { close(fd) }
        let writer = NativeMessageWriter(fileDescriptor: fd, maxMessageBytes: configuration.maxMessageBytes)
        try writer.write(request, deadline: FileDescriptorIO.deadline(after: configuration.responseTimeout))
        var reader = NativeMessageReader(fileDescriptor: fd, maxMessageBytes: configuration.maxMessageBytes)
        guard let response = try reader.next(deadline: FileDescriptorIO.deadline(after: configuration.responseTimeout)) else {
            throw NexusError.ipc("connection closed without a response")
        }
        return response
    }

    /// Async wrapper running the blocking exchange on a dedicated dispatch queue.
    public func send(_ request: Data, launchIfNeeded: Bool = false) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try self.sendSync(request, launchIfNeeded: launchIfNeeded))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Encodes a wire request, sends it and decodes the response.
    public func send(_ request: BrowserWireRequest, launchIfNeeded: Bool = false) async throws -> BrowserResponseMessage {
        let data = try await send(try request.encoded(), launchIfNeeded: launchIfNeeded)
        return try BrowserResponseMessage.decode(data)
    }

    private func connectWithRetry(launchIfNeeded: Bool) throws -> Int32 {
        let path = configuration.socketURL.path
        switch try UnixSocket.connect(path: path, timeout: configuration.connectTimeout) {
        case .connected(let fd): return fd
        case .unavailable(let reason):
            guard launchIfNeeded, let launcher else { throw NexusError.ipc("app not reachable: \(reason)") }
            try launcher.launchApp()
        }
        let deadline = MonotonicClock.now() + configuration.launchTimeout
        var lastReason = "timed out"
        while MonotonicClock.now() < deadline {
            usleep(useconds_t(configuration.retryInterval * 1_000_000))
            switch try UnixSocket.connect(path: path, timeout: configuration.connectTimeout) {
            case .connected(let fd): return fd
            case .unavailable(let reason): lastReason = reason
            }
        }
        throw NexusError.ipc("app did not start listening: \(lastReason)")
    }
}
