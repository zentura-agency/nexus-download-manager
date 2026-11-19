import Foundation
import Network
import os

/// Minimal async/await wrapper around `NWConnection`, used by the loopback test servers
/// (``LocalHTTPServer`` and protocol fakes in test targets).
///
/// Cancelling the task that awaits ``start()``, ``send(_:)`` or ``receive(maximumLength:)``
/// cancels the underlying connection.
public final class AsyncNWConnection: Sendable {
    public let connection: NWConnection
    private let queue: DispatchQueue
    /// Set once the peer finished sending; later receives return nil instead of ENODATA.
    private let reachedEOF = OSAllocatedUnfairLock(initialState: false)

    public init(connection: NWConnection, queue: DispatchQueue = DispatchQueue(label: "nexus.test.connection")) {
        self.connection = connection
        self.queue = queue
    }

    /// Creates a client TCP connection to `host:port` (not started).
    public convenience init(host: String, port: UInt16) {
        let endpointPort = NWEndpoint.Port(rawValue: port) ?? .any
        self.init(connection: NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp))
    }

    /// Starts the connection and waits until it is ready (or fails).
    public func start() async throws {
        let once = OnceFlag()
        let connection = self.connection
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
                connection.stateUpdateHandler = { state in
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
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Sends `data` and waits until the network stack has processed it.
    public func send(_ data: Data) async throws {
        let connection = self.connection
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
                connection.send(content: data, completion: .contentProcessed { error in
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                })
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Sends a UTF-8 string.
    public func send(_ text: String) async throws {
        try await send(Data(text.utf8))
    }

    /// Receives up to `maximumLength` bytes. Returns nil at end of stream.
    public func receive(maximumLength: Int = 64 * 1024) async throws -> Data? {
        let connection = self.connection
        let reachedEOF = self.reachedEOF
        while true {
            if reachedEOF.withLock({ $0 }) { return nil }
            let chunk: Data? = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data?, any Error>) in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: maximumLength) { data, _, isComplete, error in
                        if isComplete { reachedEOF.withLock { $0 = true } }
                        if let data, !data.isEmpty {
                            cont.resume(returning: data)
                        } else if let error {
                            cont.resume(throwing: error)
                        } else if isComplete {
                            cont.resume(returning: nil)
                        } else {
                            cont.resume(returning: Data())
                        }
                    }
                }
            } onCancel: {
                connection.cancel()
            }
            guard let chunk else { return nil }
            if !chunk.isEmpty { return chunk }
        }
    }

    /// Cancels the connection immediately (abortive close).
    public func cancel() {
        connection.cancel()
    }
}

/// A thread-safe flag that can be claimed exactly once.
public final class OnceFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    /// Returns true for the first caller only.
    public func claim() -> Bool {
        state.withLock { claimed in
            if claimed { return false }
            claimed = true
            return true
        }
    }
}
