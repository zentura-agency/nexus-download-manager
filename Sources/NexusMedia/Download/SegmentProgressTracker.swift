import Foundation
import os

/// Thread-safe aggregation of per-segment progress into `(bytesDone, estimatedTotal?)`.
///
/// The total is estimated from declared byte ranges plus the average size of completed segments
/// for segments whose size is not known up front. Before any segment completes, `fallbackTotal`
/// (bandwidth × duration) is used.
final class SegmentProgressTracker: Sendable {
    private struct State {
        var completedBytes: Int64 = 0
        var completedUnknownBytes: Int64 = 0
        var completedUnknownCount = 0
        var knownPendingBytes: Int64 = 0
        var unknownPendingCount = 0
        var inflight: [Int: Int64] = [:]
        var expected: [Int: Int64?] = [:]
        var lastReportedDone: Int64 = -1
    }

    private let state: OSAllocatedUnfairLock<State>
    private let fallbackTotal: Int64?
    private let report: @Sendable (Int64, Int64?) -> Void
    /// Minimum growth between two in-flight reports (completions always report).
    private let reportGranularity: Int64 = 256 * 1024

    init(jobs: [SegmentJob], fallbackTotal: Int64?, report: @escaping @Sendable (Int64, Int64?) -> Void) {
        var s = State()
        for job in jobs {
            s.expected[job.index] = job.expectedLength
            if let length = job.expectedLength { s.knownPendingBytes += length } else { s.unknownPendingCount += 1 }
        }
        state = OSAllocatedUnfairLock(initialState: s)
        self.fallbackTotal = fallbackTotal
        self.report = report
    }

    /// Cumulative bytes received so far for an in-flight job.
    func update(_ index: Int, bytes: Int64) {
        let snapshot: (Int64, Int64?)? = state.withLock { s in
            guard s.expected[index] != nil else { return nil }
            s.inflight[index] = max(0, bytes)
            let done = Self.done(s)
            guard done - s.lastReportedDone >= reportGranularity else { return nil }
            s.lastReportedDone = done
            return (done, estimate(s, done: done))
        }
        if let (done, total) = snapshot { report(done, total) }
    }

    /// Discards in-flight bytes of a job that is about to be retried.
    func reset(_ index: Int) {
        state.withLock { s in _ = s.inflight.removeValue(forKey: index) }
    }

    /// Marks a job complete with its final on-disk size (also used for segments found on resume).
    func complete(_ index: Int, size: Int64) {
        let snapshot: (Int64, Int64?)? = state.withLock { s in
            guard let expected = s.expected.removeValue(forKey: index) else { return nil }
            s.inflight.removeValue(forKey: index)
            s.completedBytes += size
            if let length = expected {
                s.knownPendingBytes -= length
            } else {
                s.unknownPendingCount -= 1
                s.completedUnknownCount += 1
                s.completedUnknownBytes += size
            }
            let done = Self.done(s)
            s.lastReportedDone = done
            return (done, estimate(s, done: done))
        }
        if let (done, total) = snapshot { report(done, total) }
    }

    /// Current `(done, total)` without reporting.
    var current: (done: Int64, total: Int64?) {
        state.withLock { s in
            let done = Self.done(s)
            return (done, estimate(s, done: done))
        }
    }

    private static func done(_ s: State) -> Int64 {
        s.completedBytes + s.inflight.values.reduce(0, +)
    }

    private func estimate(_ s: State, done: Int64) -> Int64? {
        let pendingUnknown: Int64
        if s.unknownPendingCount == 0 {
            pendingUnknown = 0
        } else if s.completedUnknownCount > 0 {
            pendingUnknown = s.completedUnknownBytes / Int64(s.completedUnknownCount) * Int64(s.unknownPendingCount)
        } else if let fallback = fallbackTotal {
            return max(fallback, done)
        } else {
            return nil
        }
        return max(done, s.completedBytes + s.knownPendingBytes + pendingUnknown)
    }
}
