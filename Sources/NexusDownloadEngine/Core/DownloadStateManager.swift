import Foundation
import NexusCore

/// Single gate for download status changes: validates every transition with
/// ``DownloadStateMachine``, persists the record, emits `.updated` and writes history.
struct DownloadStateManager: Sendable {
    let repository: any DownloadRepository
    let history: any HistoryRepository
    let events: EventBroadcaster<DownloadEvent>

    /// Applies `status` (validated), lets `mutate` adjust other fields, persists and publishes.
    @discardableResult
    func transition(_ item: inout DownloadItem, to status: DownloadStatus,
                    mutate: (inout DownloadItem) -> Void = { _ in }) async throws -> DownloadItem {
        try DownloadStateMachine.validate(from: item.status, to: status)
        item.status = status
        mutate(&item)
        item.updatedAt = Date()
        try await repository.update(item)
        events.send(.updated(item))
        if let kind = Self.historyKind(for: status) {
            await record(kind, item: item, detail: status == .failed ? item.errorMessage : nil)
        }
        return item
    }

    /// Persists and publishes a non-status change.
    func save(_ item: inout DownloadItem) async throws {
        item.updatedAt = Date()
        try await repository.update(item)
        events.send(.updated(item))
    }

    func record(_ kind: HistoryEventKind, item: DownloadItem, detail: String? = nil) async {
        let entry = HistoryEntry(downloadID: item.id, kind: kind, title: item.fileName, detail: detail,
                                 bytes: kind == .completed ? (item.totalBytes ?? item.downloadedBytes) : nil)
        do {
            try await history.append(entry)
        } catch {
            NexusLog.download.error("Cannot write history entry: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func historyKind(for status: DownloadStatus) -> HistoryEventKind? {
        switch status {
        case .downloading: return .started
        case .paused: return .paused
        case .resuming: return .resumed
        case .completed: return .completed
        case .failed: return .failed
        case .cancelled: return .cancelled
        default: return nil
        }
    }
}
