import CLibtorrentBridge
import Foundation
import NexusCore

/// Tracker bookkeeping: remembers the last announce / reply / error per tracker (libtorrent
/// does not expose a "last announce" time) and converts bridge tracker rows into
/// ``TorrentTrackerInfo``. Owned by the ``TorrentManager`` actor.
struct TorrentAnnounceManager {
    private struct Record {
        var lastAnnounce: Date?
        var lastMessage: String?
    }

    private var records: [String: [String: Record]] = [:]

    mutating func recordAnnounce(infoHash: String, url: String) {
        records[infoHash, default: [:]][url, default: Record()].lastAnnounce = Date()
    }

    mutating func recordReply(infoHash: String, url: String) {
        records[infoHash, default: [:]][url, default: Record()].lastAnnounce = Date()
        records[infoHash, default: [:]][url, default: Record()].lastMessage = nil
    }

    mutating func recordMessage(infoHash: String, url: String, message: String) {
        records[infoHash, default: [:]][url, default: Record()].lastMessage = message
    }

    mutating func forget(_ infoHash: String) {
        records.removeValue(forKey: infoHash)
    }

    func convert(_ rows: [BridgeTracker], infoHash: String) -> [TorrentTrackerInfo] {
        rows.map { t in
            let rec = records[infoHash]?[t.url]
            let status: TrackerStatus
            switch t.status {
            case Int32(NX_TRACKER_WORKING.rawValue): status = .working
            case Int32(NX_TRACKER_UPDATING.rawValue): status = .updating
            case Int32(NX_TRACKER_ERROR.rawValue): status = .error
            case Int32(NX_TRACKER_DISABLED.rawValue): status = .disabled
            default: status = .notContacted
            }
            let message = t.message.isEmpty ? rec?.lastMessage : t.message
            return TorrentTrackerInfo(
                url: t.url, tier: t.tier, status: status, message: message,
                seeds: t.scrapeComplete >= 0 ? t.scrapeComplete : nil,
                peers: t.scrapeIncomplete >= 0 ? t.scrapeIncomplete : nil,
                downloaded: t.scrapeDownloaded >= 0 ? t.scrapeDownloaded : nil,
                nextAnnounce: t.nextAnnounce > 0 ? Date(timeIntervalSince1970: TimeInterval(t.nextAnnounce)) : nil,
                lastAnnounce: rec?.lastAnnounce)
        }
    }

    /// Validates a list of new tracker URLs (deduplicated, order preserved).
    static func validatedTrackers(_ urls: [String], existing: [String]) throws -> [String] {
        var out: [String] = []
        for raw in urls {
            let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { continue }
            try TrackerURLValidator.validate(url)
            if !existing.contains(url), !out.contains(url) { out.append(url) }
        }
        return out
    }
}
