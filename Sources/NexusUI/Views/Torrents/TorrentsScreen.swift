import SwiftUI
import UniformTypeIdentifiers
import NexusCore

/// Torrents list with search, toolbar, context menu and a detail pane for a single selection.
struct TorrentsScreen: View {
    let model: AppModel
    let filter: TorrentFilter

    var body: some View {
        @Bindable var list = model.torrentList
        let rows = list.visibleRows(model.torrents.rows, filter: filter)
        let selection = model.coordinator.torrentSelection
        Group {
            if model.loadState != .loaded {
                LoadingStateView(message: "Loading torrents…")
            } else if rows.isEmpty {
                emptyState
            } else {
                VSplitView {
                    TorrentsTable(model: model, rows: rows)
                        .frame(minHeight: 160)
                    if selection.count == 1, let id = selection.first, model.torrents.row(id) != nil {
                        TorrentDetailView(model: model, torrentID: id)
                            .id(id)
                            .frame(minHeight: 220, idealHeight: 300)
                    }
                }
            }
        }
        .searchable(text: $list.searchText, placement: .toolbar, prompt: "Search torrents")
        .toolbar { TorrentsToolbar(model: model) }
        .navigationTitle(filter.title)
        .navigationSubtitle("\(rows.count) torrent\(rows.count == 1 ? "" : "s")")
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.torrentList.searchText.isEmpty {
            EmptyStateView("No Matches", systemImage: "magnifyingglass",
                           message: "No torrents match “\(model.torrentList.searchText)”.",
                           actionTitle: "Clear Search") { model.torrentList.searchText = "" }
        } else {
            EmptyStateView("No Torrents", systemImage: "point.3.connected.trianglepath.dotted",
                           message: "Open a .torrent file, paste a magnet link or drop either onto this window.",
                           actionTitle: "Open Torrent…") {
                model.coordinator.present(.addTorrent(AddTorrentPrefill()))
            }
        }
    }
}

/// Sortable torrents table.
struct TorrentsTable: View {
    let model: AppModel
    let rows: [TorrentRow]

    var body: some View {
        @Bindable var list = model.torrentList
        @Bindable var coordinator = model.coordinator
        Table(of: TorrentRow.self, selection: $coordinator.torrentSelection, sortOrder: $list.sortOrder) {
            TableColumn("Name", value: \.name) { row in
                Label {
                    Text(row.item.name).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: row.item.isPrivate ? "lock" : "point.3.connected.trianglepath.dotted")
                        .foregroundStyle(Palette.secondaryLabel)
                }
                .accessibilityLabel(row.item.name)
            }
            .width(min: 130) // W1: flexible; with the others' minimums it fits a 670pt detail area
            TableColumn("Size", value: \.sizeSortKey) { row in
                Text(row.item.hasMetadata ? Formatting.bytes(row.totalWanted) : "—").font(Typography.numeric)
            }
            .width(min: 55, ideal: 75)
            TableColumn("Progress", value: \.progressSortKey) { row in
                TorrentProgressCell(row: row)
            }
            .width(min: 80, ideal: 120)
            TableColumn("Status", value: \.statusName) { row in
                StatusBadge(row.state).help(row.item.errorMessage ?? row.state.displayName)
            }
            .width(min: 80, ideal: 100)
            TableColumn("Down", value: \.downSortKey) { row in
                Text(Formatting.speed(Double(row.downloadRate))).font(Typography.numeric)
            }
            .width(min: 55, ideal: 75)
            TableColumn("Up", value: \.upSortKey) { row in
                Text(Formatting.speed(Double(row.uploadRate))).font(Typography.numeric)
            }
            .width(min: 55, ideal: 75)
            TableColumn("Seeds/Peers", value: \.peersSortKey) { row in
                TorrentPeersCell(row: row)
            }
            .width(min: 60, ideal: 85)
            TableColumn("Ratio", value: \.ratioSortKey) { row in
                Text(Formatting.ratio(row.ratio)).font(Typography.numeric)
            }
            .width(min: 40, ideal: 50)
            TableColumn("ETA", value: \.etaSortKey) { row in
                Text(Formatting.duration(row.eta)).font(Typography.numeric).foregroundStyle(Palette.secondaryLabel)
            }
            .width(min: 45, ideal: 60)
            TableColumn("Added", value: \.addedAt) { row in
                Text(row.item.addedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .width(min: 70, ideal: 100)
        } rows: {
            ForEach(rows) { row in
                TableRow(row)
                    .itemProvider { Self.dragProvider(for: row) }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            TorrentContextMenu(model: model, ids: Array(ids))
        } primaryAction: { ids in
            for id in ids { model.revealTorrent(id) }
        }
        .onKeyPress(.space) {
            let ids = Array(coordinator.torrentSelection)
            guard !ids.isEmpty else { return .ignored }
            Task { await model.toggleTorrents(ids) }
            return .handled
        }
        .accessibilityLabel("Torrents")
    }

    static func dragProvider(for row: TorrentRow) -> NSItemProvider? {
        guard row.state.isComplete else { return nil }
        let url = TorrentLinks.contentURL(for: row.item)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSItemProvider(object: url as NSURL)
    }
}

struct TorrentProgressCell: View {
    let row: TorrentRow
    var body: some View {
        ProgressWithPercent(fraction: row.item.hasMetadata ? row.progress : nil, tone: row.state.tone)
            .accessibilityElement()
            .accessibilityLabel("Progress for \(row.item.name)")
            .accessibilityValue(Formatting.percent(row.progress))
    }
}

struct TorrentPeersCell: View {
    let row: TorrentRow
    var body: some View {
        let seeds = row.stats.map { $0.totalSeeds >= 0 ? "\(row.connectedSeeds) (\($0.totalSeeds))" : "\(row.connectedSeeds)" } ?? "0"
        let peers = row.stats.map { $0.totalPeers >= 0 ? "\(row.connectedPeers) (\($0.totalPeers))" : "\(row.connectedPeers)" } ?? "0"
        Text("\(seeds) / \(peers)")
            .font(Typography.numeric)
            .lineLimit(1)
            .accessibilityLabel("Seeds \(seeds), peers \(peers)")
    }
}

/// Toolbar for the torrents screen.
struct TorrentsToolbar: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        let ids = Array(model.coordinator.torrentSelection)
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.coordinator.present(.addTorrent(AddTorrentPrefill()))
            } label: {
                Label("Add Torrent", systemImage: "plus")
            }
            .help("Open a .torrent file or magnet link (⌘O)")
            Button {
                Task { await model.resumeTorrents(ids) }
            } label: {
                Label("Resume", systemImage: "play.fill")
            }
            .disabled(ids.isEmpty)
            .help("Resume the selected torrents")
            Button {
                Task { await model.pauseTorrents(ids) }
            } label: {
                Label("Pause", systemImage: "pause.fill")
            }
            .disabled(ids.isEmpty)
            .help("Pause the selected torrents")
            Button {
                model.requestRemoveTorrents(ids, deleteFiles: false)
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .disabled(ids.isEmpty)
            .help("Remove the selected torrents (keeps files)")
        }
    }
}
