import Foundation
import Observation
import NexusCore

/// Observable row for one torrent (persisted item + latest live stats).
@Observable
final class TorrentRow: Identifiable {
    let id: UUID
    var item: TorrentItem
    var stats: TorrentRuntimeStats?

    init(item: TorrentItem, stats: TorrentRuntimeStats? = nil) {
        self.id = item.id
        self.item = item
        self.stats = stats
    }

    var state: TorrentState { stats?.state ?? item.state }
    var progress: Double { stats?.progress ?? item.progress }
    var downloadRate: Int64 { stats?.downloadRate ?? 0 }
    var uploadRate: Int64 { stats?.uploadRate ?? 0 }
    var connectedSeeds: Int { stats?.connectedSeeds ?? 0 }
    var connectedPeers: Int { stats?.connectedPeers ?? 0 }
    var totalWanted: Int64 { stats?.totalWanted ?? item.totalWanted }
    var totalWantedDone: Int64 { stats?.totalWantedDone ?? item.totalWantedDone }
    var remainingBytes: Int64 { max(0, totalWanted - totalWantedDone) }
    var eta: TimeInterval? { state == .downloading ? stats?.eta : nil }
    var ratio: Double {
        guard let s = stats else { return item.ratio }
        if s.allTimeDownload <= 0 { return s.allTimeUpload > 0 ? .infinity : 0 }
        return s.ratio
    }

    /// The torrent is moving data or allowed to (not paused / errored / finished-idle).
    var isActive: Bool {
        switch state {
        case .downloading, .downloadingMetadata, .seeding, .checkingFiles, .checkingResumeData: return !item.isPaused
        default: return false
        }
    }

    // MARK: Sort keys

    var name: String { item.name }
    var sizeSortKey: Int64 { totalWanted }
    var progressSortKey: Double { progress }
    var statusName: String { state.displayName }
    var downSortKey: Int64 { downloadRate }
    var upSortKey: Int64 { uploadRate }
    var peersSortKey: Int { connectedSeeds * 100_000 + connectedPeers }
    var ratioSortKey: Double { ratio }
    var etaSortKey: Double { eta ?? .greatestFiniteMagnitude }
    var addedAt: Date { item.addedAt }
}

/// Id-keyed store of torrent rows.
@MainActor @Observable
final class TorrentStore {
    private(set) var rows: [TorrentRow] = []
    @ObservationIgnored private var index: [UUID: TorrentRow] = [:]

    func row(_ id: UUID) -> TorrentRow? { index[id] }
    var items: [TorrentItem] { rows.map(\.item) }

    func replaceAll(_ items: [TorrentItem]) {
        var next: [TorrentRow] = []
        var nextIndex: [UUID: TorrentRow] = [:]
        for item in items where nextIndex[item.id] == nil {
            let row = index[item.id] ?? TorrentRow(item: item)
            if row.item != item { row.item = item }
            next.append(row)
            nextIndex[item.id] = row
        }
        index = nextIndex
        rows = next
    }

    /// Inserts or updates; returns the previous item when it existed.
    @discardableResult
    func upsert(_ item: TorrentItem) -> TorrentItem? {
        if let row = index[item.id] {
            let previous = row.item
            if previous != item { row.item = item }
            if var s = row.stats, s.state != item.state {
                s.state = item.state
                row.stats = s
            }
            return previous
        }
        let row = TorrentRow(item: item)
        index[item.id] = row
        rows.append(row)
        return nil
    }

    func remove(_ id: UUID) {
        guard index.removeValue(forKey: id) != nil else { return }
        rows.removeAll { $0.id == id }
    }

    func apply(_ stats: [TorrentRuntimeStats]) {
        for s in stats {
            guard let row = index[s.id] else { continue }
            if row.stats != s { row.stats = s }
        }
    }
}
