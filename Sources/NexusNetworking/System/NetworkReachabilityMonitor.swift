import Foundation
import Network
import NexusCore
import os

/// Observes network availability with `NWPathMonitor`.
///
/// ```swift
/// let monitor = NetworkReachabilityMonitor()
/// monitor.start()
/// for await online in monitor.updates() { … }   // current value first, then changes
/// ```
public final class NetworkReachabilityMonitor: Sendable {
    /// Snapshot of the current path.
    public struct Status: Sendable, Hashable {
        public var isSatisfied: Bool
        /// Cellular / personal hotspot.
        public var isExpensive: Bool
        /// Low Data Mode.
        public var isConstrained: Bool
    }

    private struct State: Sendable {
        var monitor: NWPathMonitor?
        var status = Status(isSatisfied: true, isExpensive: false, isConstrained: false)
        var hasPath = false
        var stopped = false
        /// Set by ``simulate(satisfied:)``: real path updates are ignored from then on (tests).
        var simulated = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let broadcaster = EventBroadcaster<Bool>()
    private let queue = DispatchQueue(label: "com.nexusdm.reachability")

    public init() {}

    deinit {
        stop()
    }

    /// Starts monitoring (idempotent).
    public func start() {
        let monitor = state.withLock { s -> NWPathMonitor? in
            guard s.monitor == nil else { return nil }
            s.stopped = false
            let m = NWPathMonitor()
            s.monitor = m
            return m
        }
        guard let monitor else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            self?.apply(path)
        }
        monitor.start(queue: queue)
    }

    /// Test hook: reports `satisfied` as if the system path changed (no NWPathMonitor involved).
    public func simulate(satisfied: Bool) {
        let changed = state.withLock { s -> Bool in
            let was = s.hasPath ? s.status.isSatisfied : nil
            s.hasPath = true
            s.simulated = true
            s.status.isSatisfied = satisfied
            return was != satisfied
        }
        if changed { broadcaster.send(satisfied) }
    }

    /// Stops monitoring and finishes all ``updates()`` streams.
    public func stop() {
        let monitor = state.withLock { s -> NWPathMonitor? in
            let m = s.monitor
            s.monitor = nil
            s.stopped = true
            return m
        }
        monitor?.cancel()
        broadcaster.finish()
    }

    /// Latest known status (assumed satisfied until the first path update).
    public var status: Status { state.withLock { $0.status } }

    public var isSatisfied: Bool { status.isSatisfied }
    public var isExpensive: Bool { status.isExpensive }

    /// Stream of satisfied (`true`) / unsatisfied (`false`) transitions. Emits the current value
    /// first when a path is already known; consecutive duplicates are not emitted.
    /// After ``stop()`` (until the next ``start()``) the returned stream is already finished.
    public func updates() -> AsyncStream<Bool> {
        let (stopped, current) = state.withLock { s in (s.stopped, s.hasPath ? s.status.isSatisfied : nil) }
        if stopped { return AsyncStream { $0.finish() } }
        let stream = broadcaster.stream(bufferingNewest: 8)
        guard let current else { return stream }
        return AsyncStream(bufferingPolicy: .bufferingNewest(8)) { continuation in
            continuation.yield(current)
            let task = Task {
                for await value in stream { continuation.yield(value) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func apply(_ path: NWPath) {
        let next = Status(isSatisfied: path.status == .satisfied, isExpensive: path.isExpensive,
                          isConstrained: path.isConstrained)
        let changed = state.withLock { s -> Bool in
            if s.simulated { return false }
            let changed = !s.hasPath || s.status.isSatisfied != next.isSatisfied
            s.status = next
            s.hasPath = true
            return changed
        }
        if changed {
            NexusLog.network.info("Network \(next.isSatisfied ? "available" : "unavailable", privacy: .public)")
            broadcaster.send(next.isSatisfied)
        }
    }
}
