import SwiftUI
import NexusCore

/// Tabbed detail pane for one torrent. Only the visible tab refreshes (~1 Hz); the refresh task is
/// cancelled when the tab changes or the pane disappears.
struct TorrentDetailView: View {
    let model: AppModel
    @ViewState private var viewModel: TorrentDetailViewModel
    @ViewState private var tab: TorrentDetailTab

    init(model: AppModel, torrentID: UUID, initialTab: TorrentDetailTab = .general) {
        self.model = model
        _viewModel = ViewState(initialValue: TorrentDetailViewModel(model: model, torrentID: torrentID))
        _tab = ViewState(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Details", selection: $tab) {
                ForEach(TorrentDetailTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(Spacing.s)
            .frame(maxWidth: .infinity)
            .background(.bar)
            Divider()
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Palette.windowBackground)
        .task(id: tab) { await viewModel.run(tab: tab) }
    }

    @ViewBuilder
    private var tabContent: some View {
        if let row = viewModel.row {
            switch tab {
            case .general: TorrentGeneralTab(model: model, row: row, metadata: viewModel.metadata)
            case .files: TorrentFilesTab(viewModel: viewModel)
            case .peers: TorrentPeersTab(viewModel: viewModel, showFullIPs: model.settings.privacy.showPeerIPAddresses)
            case .trackers: TorrentTrackersTab(model: model, viewModel: viewModel)
            case .pieces: TorrentPiecesTab(viewModel: viewModel)
            case .activity: TorrentActivityTab(viewModel: viewModel)
            }
        } else {
            EmptyStateView("Torrent Removed", systemImage: "trash", message: "This torrent no longer exists.")
        }
    }
}

/// General information and per-torrent controls.
struct TorrentGeneralTab: View {
    let model: AppModel
    let row: TorrentRow
    let metadata: TorrentMetadataInfo?

    var body: some View {
        let item = row.item
        ScrollView {
            HStack(alignment: .top, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    DetailGrid(title: "Transfer", rows: [
                        .init("Status", row.state.displayName),
                        .init("Progress", Formatting.percent(row.progress)),
                        .init("Wanted", Formatting.bytes(row.totalWanted)),
                        .init("Done", Formatting.bytes(row.totalWantedDone)),
                        .init("Total Size", Formatting.bytes(item.totalSize)),
                        .init("Downloaded", Formatting.bytes(row.stats?.allTimeDownload ?? item.downloadedBytes)),
                        .init("Uploaded", Formatting.bytes(row.stats?.allTimeUpload ?? item.uploadedBytes)),
                        .init("Ratio", Formatting.ratio(row.ratio)),
                        .init("Active Time", Formatting.duration(Double(row.stats?.activeSeconds ?? item.activeSeconds))),
                        .init("Seeding Time", Formatting.duration(Double(row.stats?.seedingSeconds ?? item.seedingSeconds))),
                        .init("Availability", row.stats.map { String(format: "%.2f", $0.distributedCopies) } ?? "—"),
                    ])
                    DetailGrid(title: "Torrent", rows: [
                        .init("Info Hash v1", item.infoHashV1 ?? "—", selectable: true, monospaced: true),
                        .init("Info Hash v2", item.infoHashV2 ?? "—", selectable: true, monospaced: true),
                        .init("Save Path", item.savePath, selectable: true),
                        .init("Pieces", item.pieceCount > 0 ? "\(item.pieceCount) × \(Formatting.bytes(Int64(item.pieceLength)))" : "—"),
                        .init("Private", item.isPrivate ? "Yes (DHT and PEX disabled)" : "No"),
                        .init("Protocol", Self.protocolName(item.protocolVersion)),
                        .init("Comment", item.comment ?? metadata?.comment ?? "—", selectable: true),
                        .init("Created By", item.createdBy ?? metadata?.createdBy ?? "—"),
                        .init("Created", (item.creationDate ?? metadata?.creationDate)?.formatted(date: .abbreviated, time: .shortened) ?? "—"),
                        .init("Added", item.addedAt.formatted(date: .abbreviated, time: .shortened)),
                        .init("Completed", item.completedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—"),
                    ])
                    if let error = row.stats?.errorMessage ?? item.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(StatusTone.error.color)
                            .textSelection(.enabled)
                    }
                }
                TorrentControlsPanel(model: model, row: row)
                    .frame(width: 260)
            }
            .padding(Spacing.l)
        }
    }

    static func protocolName(_ v: TorrentProtocolVersion) -> String {
        switch v {
        case .v1: return "BitTorrent v1"
        case .v2: return "BitTorrent v2"
        case .hybrid: return "Hybrid (v1 + v2)"
        case .unknown: return "Unknown (metadata pending)"
        }
    }
}

/// Limits and controls for a torrent.
struct TorrentControlsPanel: View {
    let model: AppModel
    let row: TorrentRow

    var body: some View {
        let item = row.item
        let id = row.id
        VStack(alignment: .leading, spacing: Spacing.m) {
            SectionHeader("Controls")
            HStack {
                if item.isPaused || row.state == .paused {
                    Button("Resume") { Task { await model.resumeTorrents([id]) } }
                } else {
                    Button("Pause") { Task { await model.pauseTorrents([id]) } }
                }
                Button("Stop") { Task { await model.stopTorrents([id]) } }
            }
            HStack {
                Button("Recheck") { Task { await model.recheckTorrents([id]) } }
                Button("Reannounce") { Task { await model.reannounceTorrents([id]) } }
            }
            Toggle("Sequential download", isOn: Binding(
                get: { item.isSequential },
                set: { enabled in Task { await model.setSequential([id], enabled: enabled) } }))
            Picker("Priority", selection: Binding(
                get: { item.downloadPriority },
                set: { p in Task { await model.setTorrentPriority([id], download: p, upload: item.uploadPriority) } })) {
                ForEach(TorrentPriority.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            Divider()
            SectionHeader("Limits")
            DetailGrid(title: "", rows: [
                .init("Download", item.downloadLimit > 0 ? Formatting.speed(Double(item.downloadLimit)) : "Unlimited"),
                .init("Upload", item.uploadLimit > 0 ? Formatting.speed(Double(item.uploadLimit)) : "Unlimited"),
                .init("Connections", item.maxConnections > 0 ? "\(item.maxConnections)" : "Global default"),
                .init("Seeding", SeedingPolicyText.describe(item.seedingPolicy)),
            ])
            HStack {
                Button("Limits…") { model.coordinator.present(.torrentLimits(id)) }
                Button("Seeding Policy…") { model.coordinator.present(.seedingPolicy(id)) }
            }
            Button("Copy Magnet Link") { model.copyMagnets([id]) }
        }
        .controlSize(.small)
    }
}

/// Human-readable seeding policy.
enum SeedingPolicyText {
    static func describe(_ policy: SeedingPolicy) -> String {
        switch policy {
        case .useGlobal: return "Global limits"
        case .unlimited: return "Seed indefinitely"
        case .noSeeding: return "Don't seed"
        case .custom(let ratio, let minutes):
            let parts = [ratio.map { "ratio \(Formatting.ratio($0))" }, minutes.map { "\($0) min" }].compactMap { $0 }
            return parts.isEmpty ? "Custom (no limits)" : "Stop at " + parts.joined(separator: " or ")
        }
    }
}

/// Live speed chart and history for one torrent.
struct TorrentActivityTab: View {
    let viewModel: TorrentDetailViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                SectionHeader("Speed", subtitle: "Live while this tab is visible")
                SpeedChart(samples: viewModel.speedSamples.samples, height: 140)
                SectionHeader("History")
                RecentActivityList(entries: viewModel.history, selection: .constant([]))
            }
            .padding(Spacing.l)
        }
    }
}
