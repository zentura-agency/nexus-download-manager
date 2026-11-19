import Foundation
import NexusCore

/// Pure queue-selection logic (the engine's `DownloadQueue` policy), kept separate so it can
/// be unit tested without networking.
///
/// Rules: only `.queued` items in running queues are eligible; ordering is priority (high first),
/// then queue position, then creation date; the global cap and each queue's `maxConcurrent`
/// are both respected.
public enum QueueSelector {
    public static func itemsToStart(
        items: [DownloadItem],
        activeIDs: Set<UUID>,
        queues: [DownloadQueueInfo],
        globalLimit: Int
    ) -> [UUID] {
        let defaultQueue = queues.first(where: \.isDefault)
        let queueByID = Dictionary(uniqueKeysWithValues: queues.map { ($0.id, $0) })
        func queue(of item: DownloadItem) -> DownloadQueueInfo? {
            if let id = item.queueID, let q = queueByID[id] { return q }
            return defaultQueue
        }
        var activePerQueue: [Int64: Int] = [:]
        for item in items where activeIDs.contains(item.id) {
            if let q = queue(of: item) { activePerQueue[q.id, default: 0] += 1 }
        }
        var free = max(0, globalLimit - activeIDs.count)
        guard free > 0 else { return [] }

        let candidates = items
            .filter { $0.status == .queued && !activeIDs.contains($0.id) }
            .sorted { a, b in
                if a.priority != b.priority { return a.priority > b.priority }
                if a.queuePosition != b.queuePosition { return a.queuePosition < b.queuePosition }
                return a.createdAt < b.createdAt
            }
        var result: [UUID] = []
        for item in candidates where free > 0 {
            let q = queue(of: item)
            if let q {
                guard q.isRunning else { continue }
                let used = activePerQueue[q.id, default: 0]
                guard used < max(1, q.maxConcurrent) else { continue }
                activePerQueue[q.id] = used + 1
            }
            result.append(item.id)
            free -= 1
        }
        return result
    }
}
