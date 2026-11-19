import Foundation
import Network
import NexusCore
import os

/// async/await wrapper around a TCP `NWConnection` (FTP control and data channels).
/// Cancelling an awaiting task cancels the connection.
final class NWConnectionChannel: Sendable {
    let connection: NWConnection
    private let queue = DispatchQueue(label: "com.nexusdm.ftp.connection")
    /// Set once the peer finished sending; later receives return nil instead of ENODATA.
    private let reachedEOF = OSAllocatedUnfairLock(initialState: false)

    init(host: String, port: UInt16) {
        let p = NWEndpoint.Port(rawValue: port) ?? .any
        let params = NWParameters.tcp
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
        }
        connection = NWConnection(host: NWEndpoint.Host(host), port: p, using: params)
    }

    /// Connects, failing with ``NexusError/timeout`` after `timeout` seconds.
    func open(timeout: TimeInterval) async throws {
        let connection = self.connection
        let queue = self.queue
        try await withDeadline(timeout) {
            let resumed = OSAllocatedUnfairLock(initialState: false)
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
                    @Sendable func finish(_ error: (any Error)?) {
                        let first = resumed.withLock { done -> Bool in
                            if done { return false }
                            done = true
                            return true
                        }
                        guard first else { return }
                        if let error { cont.resume(throwing: error) } else { cont.resume() }
                    }
                    connection.stateUpdateHandler = { state in
                        switch state {
                        case .ready: finish(nil)
                        case .failed(let e): finish(NexusError.network(e.localizedDescription, retryable: true))
                        case .waiting(let e): finish(NexusError.network(e.localizedDescription, retryable: true))
                        case .cancelled: finish(NexusError.cancelled)
                        default: break
                        }
                    }
                    connection.start(queue: queue)
                }
            } onCancel: {
                connection.cancel()
            }
        }
    }

    func send(_ data: Data) async throws {
        let connection = self.connection
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
                connection.send(content: data, completion: .contentProcessed { error in
                    if let error {
                        cont.resume(throwing: NexusError.network(error.localizedDescription, retryable: true))
                    } else {
                        cont.resume()
                    }
                })
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Receives up to `maximumLength` bytes; nil at end of stream.
    func receive(maximumLength: Int) async throws -> Data? {
        let connection = self.connection
        let reachedEOF = self.reachedEOF
        while true {
            if reachedEOF.withLock({ $0 }) { return nil }
            try Task.checkCancellation()
            let chunk: Data? = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data?, any Error>) in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: maximumLength) { data, _, isComplete, error in
                        if isComplete { reachedEOF.withLock { $0 = true } }
                        if let data, !data.isEmpty {
                            cont.resume(returning: data)
                        } else if let error {
                            cont.resume(throwing: NexusError.network(error.localizedDescription, retryable: true))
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

    func close() {
        connection.cancel()
    }
}

/// Runs `operation`, throwing ``NexusError/timeout`` if it does not finish within `seconds`.
/// The operation is cancelled on timeout.
func withDeadline<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0.001, seconds) * 1_000_000_000))
            throw NexusError.timeout
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw NexusError.timeout }
        return result
    }
}
