import Foundation
import Observation
import NexusCore

/// Download inspector state. Live data comes from the row's snapshot; for inactive downloads the
/// engine's last snapshot (persisted segments) is loaded once.
@MainActor @Observable
final class DownloadDetailViewModel {
    let model: AppModel
    let downloadID: UUID
    private(set) var storedSnapshot: DownloadProgressSnapshot?

    init(model: AppModel, downloadID: UUID) {
        self.model = model
        self.downloadID = downloadID
    }

    var row: DownloadRow? { model.downloads.row(downloadID) }

    /// Segments to visualize: live when active, else the engine's last known snapshot.
    var segments: [SegmentProgress] {
        if let live = row?.snapshot, !live.segments.isEmpty { return live.segments }
        return storedSnapshot?.segments ?? []
    }

    /// Loads the engine snapshot for inactive downloads.
    func load() async {
        guard row?.snapshot == nil else { return }
        storedSnapshot = await model.services.downloads.snapshot(downloadID)
    }

    var categoryName: String {
        guard let item = row?.item else { return "—" }
        let id = DownloadListViewModel.effectiveCategoryID(of: item, categories: model.categories)
        return model.category(id)?.name ?? "Others"
    }

    /// Text describing the SHA-256 verification result.
    var checksumSummary: String? {
        guard let item = row?.item else { return nil }
        switch (item.expectedSHA256?.lowercased(), item.actualSHA256?.lowercased()) {
        case let (e?, a?): return e == a ? "Matches expected hash" : "Does not match expected hash"
        case (_?, nil): return "Not verified yet"
        default: return nil
        }
    }
}
