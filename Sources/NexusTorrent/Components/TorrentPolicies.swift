import CLibtorrentBridge
import Foundation
import NexusCore

/// Seeding limits enforced in Swift (qBittorrent semantics): evaluated every stats tick for
/// completed, running torrents; the torrent is paused when a limit is reached.
enum SeedingPolicyEvaluator {
    enum Decision: Equatable {
        case keepSeeding
        case stop(reason: String)
    }

    /// qBittorrent's "real ratio": uploaded / downloaded, where torrents that were mostly
    /// already present on disk (downloaded < 1 % of done) use the completed size instead.
    static func ratio(upload: Int64, download: Int64, totalDone: Int64) -> Double {
        let denominator = Double(download) < Double(totalDone) * 0.01 ? totalDone : download
        guard denominator > 0 else { return upload > 0 ? .infinity : 0 }
        return Double(upload) / Double(denominator)
    }

    static func evaluate(policy: SeedingPolicy, global: TorrentSettings, ratio: Double,
                         seedingSeconds: Int64) -> Decision {
        let limits: (ratio: Double?, minutes: Int?)
        switch policy {
        case .noSeeding:
            return .stop(reason: "Seeding disabled for this torrent")
        case .unlimited:
            return .keepSeeding
        case .custom(let r, let m):
            limits = (r, m)
        case .useGlobal:
            if global.seedIndefinitely { return .keepSeeding }
            limits = (global.seedRatioLimit, global.seedTimeLimitMinutes)
        }
        if let r = limits.ratio, r >= 0, ratio >= r {
            return .stop(reason: String(format: "Share ratio limit %.2f reached", r))
        }
        if let m = limits.minutes, m >= 0, seedingSeconds >= Int64(m) * 60 {
            return .stop(reason: "Seeding time limit of \(m) min reached")
        }
        return .keepSeeding
    }
}

/// Maps libtorrent status onto ``TorrentState``.
enum TorrentStateMapper {
    static func state(for s: BridgeStatus) -> TorrentState {
        if s.hasError { return .error }
        if s.isPaused { return s.isAutoManaged ? .queued : .paused }
        switch Int32(s.state) {
        case Int32(NX_STATE_CHECKING_FILES.rawValue): return .checkingFiles
        case Int32(NX_STATE_CHECKING_RESUME_DATA.rawValue): return .checkingResumeData
        case Int32(NX_STATE_DOWNLOADING_METADATA.rawValue): return .downloadingMetadata
        case Int32(NX_STATE_DOWNLOADING.rawValue): return .downloading
        case Int32(NX_STATE_FINISHED.rawValue), Int32(NX_STATE_SEEDING.rawValue):
            // With every file deselected ("select files after metadata") libtorrent reports
            // "finished" although nothing was downloaded; present it as waiting to download.
            if s.hasMetadata, s.totalWanted == 0 { return .downloading }
            return s.state == Int(NX_STATE_SEEDING.rawValue) ? .seeding : .finished
        default: return .added
        }
    }

    /// True when the torrent has completed all wanted data.
    static func isComplete(_ s: BridgeStatus) -> Bool {
        s.hasMetadata && s.totalWanted > 0 && s.totalWantedDone >= s.totalWanted
            && (s.state == Int(NX_STATE_FINISHED.rawValue) || s.state == Int(NX_STATE_SEEDING.rawValue))
    }
}

/// Priority mapping (documented in the public API):
/// - download priority -> queue position: high = move to top, low = move to bottom, normal = unchanged;
/// - upload priority -> unchoke slots (`max_uploads`): low = 2, normal = settings
///   `maxUploadSlotsPerTorrent`, high = unlimited.
enum TorrentPriorityMapper {
    static func maxUploads(for priority: TorrentPriority, settings: TorrentSettings) -> Int {
        switch priority {
        case .low: return 2
        case .normal: return max(1, settings.maxUploadSlotsPerTorrent)
        case .high: return 0  // 0 = unlimited in the bridge
        }
    }

    static func queueMove(for priority: TorrentPriority) -> nx_queue_move? {
        switch priority {
        case .high: return NX_QUEUE_TOP
        case .low: return NX_QUEUE_BOTTOM
        case .normal: return nil
        }
    }

    static func maxConnections(for item: TorrentItem, settings: TorrentSettings) -> Int {
        item.maxConnections > 0 ? item.maxConnections : settings.maxConnectionsPerTorrent
    }
}
