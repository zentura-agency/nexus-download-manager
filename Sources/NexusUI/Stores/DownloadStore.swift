import Foundation
import Observation
import NexusCore

/// Observable row for one download. Table cells read only the properties they display, so a
/// progress tick re-renders just the affected cells instead of the whole table.
///
/// Rows are main-thread objects owned by ``DownloadStore`` (not `Sendable`).
@Observable
final class DownloadRow: Identifiable {
    let id: UUID
    /// Persisted state from `DownloadEvent.added/updated`.
    var item: DownloadItem
    /// Latest live progress (nil when not active).
    var snapshot: DownloadProgressSnapshot?

    init(item: DownloadItem, snapshot: DownloadProgressSnapshot? = nil) {
        self.id = item.id
        self.item = item
        self.snapshot = snapshot
    }

    // MARK: Display values (prefer live snapshot data)

    /// Status for display: the live snapshot while active, otherwise the persisted status.
    var status: DownloadStatus { snapshot?.status ?? item.status }
    var downloadedBytes: Int64 { snapshot?.downloadedBytes ?? item.downloadedBytes }
    var totalBytes: Int64? { snapshot?.totalBytes ?? item.totalBytes }
    var fraction: Double? {
        guard let total = totalBytes, total > 0 else { return status == .completed ? 1 : nil }
        return min(1, max(0, Double(downloadedBytes) / Double(total)))
    }
    var bytesPerSecond: Double { status.isActive ? (snapshot?.bytesPerSecond ?? 0) : 0 }
    var eta: TimeInterval? { status.isActive ? snapshot?.eta : nil }
    var activeConnections: Int { status.isActive ? (snapshot?.activeConnections ?? 0) : 0 }
    var remainingBytes: Int64 {
        guard let total = totalBytes else { return 0 }
        return max(0, total - downloadedBytes)
    }

    // MARK: Sort keys (Comparable, used with KeyPathComparator)

    var fileName: String { item.fileName }
    var sizeSortKey: Int64 { totalBytes ?? -1 }
    var progressSortKey: Double { fraction ?? -1 }
    var speedSortKey: Double { bytesPerSecond }
    var etaSortKey: Double { eta ?? .greatestFiniteMagnitude }
    var statusName: String { status.displayName }
    var categorySortKey: Int64 { item.categoryID ?? CategoryClassifier.othersID }
    var createdAt: Date { item.createdAt }
    var queuePosition: Int { item.queuePosition }
}

/// Id-keyed store of download rows. Membership changes (add/remove) are observable through
/// `rows`; per-row updates only notify observers of that row.
@MainActor @Observable
final class DownloadStore {
    /// Rows in insertion order.
    private(set) var rows: [DownloadRow] = []
    @ObservationIgnored private var index: [UUID: DownloadRow] = [:]

    func row(_ id: UUID) -> DownloadRow? { index[id] }

    var items: [DownloadItem] { rows.map(\.item) }
    var isEmpty: Bool { rows.isEmpty }

    /// Replaces all rows (initial load / reload), keeping existing row objects where possible.
    func replaceAll(_ items: [DownloadItem]) {
        var next: [DownloadRow] = []
        var nextIndex: [UUID: DownloadRow] = [:]
        for item in items where nextIndex[item.id] == nil {
            let row = index[item.id] ?? DownloadRow(item: item)
            if row.item != item { row.item = item }
            next.append(row)
            nextIndex[item.id] = row
        }
        index = nextIndex
        rows = next
    }

    /// Inserts or updates a row. Returns the previous persisted item, if any.
    @discardableResult
    func upsert(_ item: DownloadItem) -> DownloadItem? {
        if let row = index[item.id] {
            let previous = row.item
            if previous != item { row.item = item }
            if !item.status.isActive, row.snapshot != nil { row.snapshot = nil }
            return previous
        }
        let row = DownloadRow(item: item)
        index[item.id] = row
        rows.append(row)
        return nil
    }

    /// Adds a download returned by an add call. Engine events may already have delivered a newer
    /// state (fast downloads finish before the add call returns); an existing row is never
    /// overwritten with the older "queued" copy (B29).
    func insertIfAbsent(_ item: DownloadItem) {
        guard index[item.id] == nil else { return }
        _ = upsert(item)
    }

    func remove(_ id: UUID) {
        guard index.removeValue(forKey: id) != nil else { return }
        rows.removeAll { $0.id == id }
    }

    /// Applies live progress snapshots to their rows (unknown ids are ignored).
    func apply(_ snapshots: [DownloadProgressSnapshot]) {
        for snap in snapshots {
            guard let row = index[snap.id] else { continue }
            if row.snapshot != snap { row.snapshot = snap }
        }
    }
}
