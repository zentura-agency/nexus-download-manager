import Foundation
import NexusCore

/// Pure queue-selection logic (the engine's `DownloadQueue` policy), kept separate so it can
/// be unit tested without networking.
///
/// Rules: only `.queued` items in running queues are eligible; ordering is priority (high first),
/// then queue position, then creation date; the global cap and each queue's `maxConcurrent`
/// are both respected.
public enum QueueSelector {
    /// Running downloads over the current limits after a limit was lowered (B30). The lowest
    /// priority, then the latest in queue order, go back to "queued" first; their progress is kept.
    public static func itemsOverLimit(
        items: [DownloadItem],
        activeIDs: Set<UUID>,
        queues: [DownloadQueueInfo],
        globalLimit: Int
    ) -> [UUID] {
        let defaultQueue = queues.first(where: \.isDefault)
        let queueByID = Dictionary(uniqueKeysWithValues: queues.map { ($0.id, $0) })
        let running = items.filter { activeIDs.contains($0.id) }.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            if a.queuePosition != b.queuePosition { return a.queuePosition < b.queuePosition }
            return a.createdAt < b.createdAt
        }
        var kept = 0
        var perQueue: [Int64: Int] = [:]
        var over: [UUID] = []
        for item in running {
            let q = item.queueID.flatMap { queueByID[$0] } ?? defaultQueue
            let queueFull = q.map { perQueue[$0.id, default: 0] >= max(1, $0.maxConcurrent) } ?? false
            if kept >= max(1, globalLimit) || queueFull {
                over.append(item.id)
            } else {
                kept += 1
                if let q { perQueue[q.id, default: 0] += 1 }
            }
        }
        return over
    }

    /// `siteLimit`: at most this many site videos (`.site`, run by the site engine) at once
    /// (Settings `siteVideo.maxConcurrentSiteJobs`; gentler on the sites' guest limits). Other
    /// downloads still use the free slots.
    public static func itemsToStart(
        items: [DownloadItem],
        activeIDs: Set<UUID>,
        queues: [DownloadQueueInfo],
        globalLimit: Int,
        siteLimit: Int = .max
    ) -> [UUID] {
        let defaultQueue = queues.first(where: \.isDefault)
        let queueByID = Dictionary(uniqueKeysWithValues: queues.map { ($0.id, $0) })
        func queue(of item: DownloadItem) -> DownloadQueueInfo? {
            if let id = item.queueID, let q = queueByID[id] { return q }
            return defaultQueue
        }
        var activePerQueue: [Int64: Int] = [:]
        var activeSite = 0
        for item in items where activeIDs.contains(item.id) {
            if let q = queue(of: item) { activePerQueue[q.id, default: 0] += 1 }
            if item.kind == .site { activeSite += 1 }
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
            if item.kind == .site, activeSite >= max(1, siteLimit) { continue }
            let q = queue(of: item)
            if let q {
                guard q.isRunning else { continue }
                let used = activePerQueue[q.id, default: 0]
                guard used < max(1, q.maxConcurrent) else { continue }
                activePerQueue[q.id] = used + 1
            }
            if item.kind == .site { activeSite += 1 }
            result.append(item.id)
            free -= 1
        }
        return result
    }
}
