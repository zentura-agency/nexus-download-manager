import Foundation
import NexusCore

/// Global, bounded pool of HTTP connection slots shared by every download
/// (`settings.resources.maxTotalHTTPConnections`). This is the engine's
/// `DownloadWorkerPool`: a worker must hold a slot for the whole lifetime of its
/// connection, so the total number of simultaneous connections never exceeds the cap.
public actor ConnectionBudget {
    private var capacity: Int
    private var inUse = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []

    public init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    public var slotsInUse: Int { inUse }
    public var limit: Int { capacity }
    public var available: Int { max(0, capacity - inUse) }
    /// True while another download waits for a connection slot.
    public var hasWaiters: Bool { !waiters.isEmpty }

    /// Downloads currently transferring (B35: fair share of the connection pool).
    private var members: Set<UUID> = []
    public func join(_ id: UUID) { members.insert(id) }
    public func leave(_ id: UUID) { members.remove(id) }
    /// Connections each running download may hold when the pool is shared.
    public var fairShare: Int { max(1, capacity / max(1, members.count)) }

    /// Changes the cap. Lowering it never interrupts running connections; it only delays new ones.
    public func setCapacity(_ newValue: Int) {
        capacity = max(1, newValue)
        wakeWaiters()
    }

    /// Takes a slot without waiting. Returns false when none is free.
    public func tryAcquire() -> Bool {
        guard inUse < capacity, waiters.isEmpty else { return false }
        inUse += 1
        return true
    }

    /// Waits for a slot (FIFO). Throws `CancellationError` if the waiting task is cancelled.
    public func acquire() async throws {
        try Task.checkCancellation()
        if inUse < capacity && waiters.isEmpty {
            inUse += 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                waiters.append((id, c))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    public func release() {
        inUse = max(0, inUse - 1)
        wakeWaiters()
    }

    private func wakeWaiters() {
        while inUse < capacity, !waiters.isEmpty {
            let w = waiters.removeFirst()
            inUse += 1
            w.continuation.resume()
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let idx = waiters.firstIndex(where: { $0.id == id }) else { return }
        let w = waiters.remove(at: idx)
        w.continuation.resume(throwing: CancellationError())
    }
}
