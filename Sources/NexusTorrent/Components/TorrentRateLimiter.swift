import CLibtorrentBridge
import Foundation
import NexusCore

/// Bandwidth limits: global limits go into the session's settings_pack, per-torrent limits
/// onto the torrent handle (libtorrent enforces both; 0 = unlimited everywhere).
struct TorrentRateLimiter: Sendable {
    let session: TorrentSession

    /// Effective global limits; a schedule override replaces the configured download limit.
    static func globalLimits(settings: TorrentSettings, downloadOverride: Int64?) -> (download: Int64, upload: Int64) {
        let download = downloadOverride.map { max(0, $0) } ?? max(0, settings.globalDownloadLimit)
        return (download, max(0, settings.globalUploadLimit))
    }

    /// Bytes/s as the bridge's `int` (0 = unlimited).
    static func clamp(_ value: Int64) -> Int32 {
        value <= 0 ? 0 : Int32(clamping: value)
    }

    /// Applies per-torrent download/upload limits (bytes/s, 0 = unlimited).
    func apply(infoHash: String, download: Int64, upload: Int64) throws {
        guard download >= 0, upload >= 0 else { throw NexusError.invalidArgument("negative rate limit") }
        try session.setLimits(infoHash, download: download, upload: upload)
    }
}
