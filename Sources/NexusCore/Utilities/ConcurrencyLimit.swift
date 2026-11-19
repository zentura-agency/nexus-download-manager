import Foundation

/// How many downloads can run at once, and which setting decides it (U2).
/// The scheduler applies both the global setting and each running queue's own limit; the lower
/// one wins for that queue. This type only explains that rule; it does not change scheduling.
public struct EffectiveConcurrency: Sendable, Hashable {
    public let effective: Int
    public let globalLimit: Int
    /// The running queue whose own limit is lower than the global setting, if any.
    public let limitingQueue: String?
    public let queueLimit: Int?

    public init(globalLimit: Int, queues: [DownloadQueueInfo]) {
        self.globalLimit = max(1, globalLimit)
        let running = queues.filter(\.isRunning)
        let queueTotal = running.reduce(0) { $0 + max(1, $1.maxConcurrent) }
        effective = running.isEmpty ? 0 : min(self.globalLimit, queueTotal)
        if let q = running.min(by: { $0.maxConcurrent < $1.maxConcurrent }), running.count == 1, q.maxConcurrent < self.globalLimit {
            limitingQueue = q.name
            queueLimit = q.maxConcurrent
        } else {
            limitingQueue = nil
            queueLimit = nil
        }
    }

    /// One-line explanation shown under the Settings value.
    public var explanation: String {
        if effective == 0 { return "No queue is running, so no downloads start until you start one in Scheduler." }
        if let limitingQueue, let queueLimit {
            return "Downloads actually run \(queueLimit) at a time: the “\(limitingQueue)” queue allows \(queueLimit). "
                + "Raise it in Scheduler to use all \(globalLimit)."
        }
        if effective < globalLimit {
            return "Up to \(effective) at a time: that is the total the running queues allow."
        }
        return "Up to \(effective) downloads run at a time."
    }
}
