import Foundation
import NexusCore

/// Speed limits for site videos (docs/SITE_VIDEO_DESIGN.md, section 10, item 3). yt-dlp runs as its
/// own process and is limited with `--limit-rate` when it starts; its bytes never pass through the
/// in-process limiters. So:
/// - each site video gets the lower of its own limit and an equal share of the global limit (or of
///   a schedule's bandwidth override) among the site videos running;
/// - a running site video restarts, keeping its partial files, when its limit changes: the user
///   changes it or the global limit, or another site video starts and the share gets smaller.
extension DownloadManager {
    /// `--limit-rate` in bytes per second (nil = unlimited).
    nonisolated static func siteRateLimit(item: Int64?, global: Int64, activeSiteJobs: Int) -> Int64? {
        let share: Int64? = global > 0 ? max(1, global / Int64(max(1, activeSiteJobs))) : nil
        return [item, share].compactMap { $0 }.filter { $0 > 0 }.min()
    }

    /// The global limit in force: a schedule's override, else the setting (0 = unlimited).
    var effectiveGlobalLimit: Int64 { globalOverride ?? settings.downloads.globalSpeedLimit }

    var runningSiteJobIDs: [UUID] { running.keys.filter { items[$0]?.kind == .site } }

    /// The limit `id` should run with now (it counts itself when it is running).
    func siteRateLimit(for id: UUID) -> Int64? {
        Self.siteRateLimit(item: items[id]?.speedLimit, global: effectiveGlobalLimit,
                           activeSiteJobs: max(1, runningSiteJobIDs.count))
    }

    /// Restarts running site videos whose `--limit-rate` no longer fits. With `onlyStricter`, only
    /// those now allowed less (another site video started); otherwise any change (the user changed
    /// a limit). Restarted videos go back to "queued" and continue from their partial files.
    func reapplySiteLimits(except skipped: UUID? = nil, onlyStricter: Bool) async {
        var restart: [UUID] = []
        for id in runningSiteJobIDs where id != skipped {
            guard let applied = siteRateLimits[id] else { continue }   // not started its engine yet
            let desired = siteRateLimit(for: id) ?? 0
            guard desired != applied else { continue }
            let stricter = desired > 0 && (applied == 0 || desired < applied)
            if onlyStricter && !stricter { continue }
            restart.append(id)
        }
        for id in restart where running[id] != nil {
            NexusLog.download.info("site download restarts with its new speed limit")
            stopIntents[id] = .requeue
            await stopRunning(id)
            _ = try? await transition(id, to: .queued)
            stopIntents[id] = nil
        }
        if !restart.isEmpty { schedule() }
    }
}
