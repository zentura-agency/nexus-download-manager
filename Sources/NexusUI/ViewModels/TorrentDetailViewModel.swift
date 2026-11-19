import Foundation
import Observation
import NexusCore

/// Tabs of the torrent detail pane.
enum TorrentDetailTab: String, CaseIterable, Identifiable, Sendable {
    case general, files, peers, trackers, pieces, activity
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Torrent detail data. The visible tab refreshes about once per second while the pane is on
/// screen (`run(tab:)` is driven by `.task(id:)`, so it is cancelled on disappear or tab change).
@MainActor @Observable
final class TorrentDetailViewModel {
    let model: AppModel
    let torrentID: UUID

    private(set) var files: [TorrentFileEntry] = []
    private(set) var peers: [TorrentPeerInfo] = []
    private(set) var trackers: [TorrentTrackerInfo] = []
    private(set) var pieces: TorrentPieceMap?
    private(set) var metadata: TorrentMetadataInfo?
    private(set) var history: [HistoryEntry] = []
    private(set) var speedSamples = SpeedSampleBuffer(capacity: 120)
    private(set) var loadedTabs: Set<TorrentDetailTab> = []
    /// Last refresh error per tab (shown inline; first occurrence also raised as a banner).
    private(set) var errors: [TorrentDetailTab: String] = [:]
    /// Number of completed refreshes (diagnostics/tests).
    private(set) var refreshCount = 0
    @ObservationIgnored private var historyTick = 0

    init(model: AppModel, torrentID: UUID) {
        self.model = model
        self.torrentID = torrentID
    }

    var row: TorrentRow? { model.torrents.row(torrentID) }
    var fileTree: [FileTreeNode] { FileTree.build(files) }
    var filePriorities: [Int: TorrentFilePriority] {
        Dictionary(files.map { ($0.index, $0.priority) }, uniquingKeysWith: { a, _ in a })
    }

    /// Refreshes `tab` every `interval` until the task is cancelled.
    func run(tab: TorrentDetailTab, interval: Duration = .seconds(1)) async {
        while !Task.isCancelled {
            await refresh(tab)
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }

    /// Loads data for one tab.
    func refresh(_ tab: TorrentDetailTab) async {
        let engine = model.services.torrents
        let id = torrentID
        do {
            switch tab {
            case .general:
                if metadata == nil { metadata = await engine.metadata(id) }
            case .files:
                files = try await engine.files(id)
            case .peers:
                peers = try await engine.peers(id)
            case .trackers:
                trackers = try await engine.trackers(id)
            case .pieces:
                pieces = try await engine.pieces(id)
            case .activity:
                if let r = row {
                    speedSamples.append(download: Double(r.downloadRate), upload: Double(r.uploadRate), at: Date())
                }
                if historyTick % 5 == 0 { history = try await model.services.history.fetch(torrentID: id) }
                historyTick += 1
            }
            errors[tab] = nil
            loadedTabs.insert(tab)
        } catch {
            if Task.isCancelled { return }
            let message = NexusError.wrap(error).errorDescription ?? error.localizedDescription
            if errors[tab] != message { model.coordinator.report(error, context: "Torrent \(tab.title)") }
            errors[tab] = message
            loadedTabs.insert(tab)
        }
        refreshCount += 1
    }

    /// Applies a priority to files and refreshes the list.
    func setPriority(_ priority: TorrentFilePriority, for node: FileTreeNode) async {
        let changes = Dictionary(uniqueKeysWithValues: node.fileIndices.map { ($0, priority) })
        if await model.setFilePriorities(torrentID, priorities: changes) {
            await refresh(.files)
        }
    }

    func addTrackersAllowed() -> Bool { !(row?.item.isPrivate ?? true) }
}

/// Peer address display with optional masking of the last IPv4 octet / IPv6 group.
enum PeerAddressFormatter {
    static func display(_ ip: String, reveal: Bool) -> String {
        guard !reveal else { return ip }
        if ip.contains(":") {
            var groups = ip.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            if let last = groups.indices.last { groups[last] = "xxxx" }
            return groups.joined(separator: ":")
        }
        var octets = ip.split(separator: ".").map(String.init)
        guard octets.count == 4 else { return ip }
        octets[3] = "x"
        return octets.joined(separator: ".")
    }
}
