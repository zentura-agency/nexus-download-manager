import SwiftUI
import NexusCore

/// Inline error / loading wrapper for detail tabs.
struct TabStateWrapper<Content: View>: View {
    let isLoaded: Bool
    let error: String?
    let isEmpty: Bool
    let emptyTitle: String
    let emptyMessage: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        if !isLoaded {
            LoadingStateView()
        } else if let error {
            EmptyStateView("Couldn't Load", systemImage: "exclamationmark.triangle", message: error)
        } else if isEmpty {
            EmptyStateView(emptyTitle, systemImage: "tray", message: emptyMessage)
        } else {
            content()
        }
    }
}

/// File outline with progress and per-file priority.
struct TorrentFilesTab: View {
    let viewModel: TorrentDetailViewModel

    var body: some View {
        let files = viewModel.files
        TabStateWrapper(isLoaded: viewModel.loadedTabs.contains(.files), error: viewModel.errors[.files],
                        isEmpty: files.isEmpty, emptyTitle: "No Files Yet",
                        emptyMessage: "The file list appears when the torrent's metadata has been received.") {
            let downloaded = Dictionary(files.map { ($0.index, $0.downloadedBytes) }, uniquingKeysWith: { a, _ in a })
            let priorities = viewModel.filePriorities
            List(viewModel.fileTree, children: \.children) { node in
                TorrentFileRow(node: node, downloaded: node.fileIndices.reduce(0) { $0 + (downloaded[$1] ?? 0) },
                               priority: FileTree.uniformPriority(of: node, priorities: priorities)) { priority in
                    Task { await viewModel.setPriority(priority, for: node) }
                }
            }
            .listStyle(.inset)
        }
    }
}

struct TorrentFileRow: View {
    let node: FileTreeNode
    let downloaded: Int64
    let priority: TorrentFilePriority?
    let onPriority: @MainActor @Sendable (TorrentFilePriority) -> Void

    var body: some View {
        let fraction = node.size > 0 ? Double(downloaded) / Double(node.size) : 1
        HStack(spacing: Spacing.m) {
            Label(node.name, systemImage: node.isFolder ? "folder" : "doc")
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Spacing.s)
            Text(Formatting.bytes(node.size))
                .font(Typography.monoCaption)
                .foregroundStyle(Palette.secondaryLabel)
                .frame(width: 80, alignment: .trailing)
            ProgressWithPercent(fraction: fraction, tone: .info)
                .frame(width: 150)
            // A closure, not the function value itself: Swift 6.3 crashes converting the latter to
            // Binding's @isolated(any) setter.
            Picker("Priority", selection: Binding(get: { priority ?? .normal }, set: { onPriority($0) })) {
                ForEach(TorrentFilePriority.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 140)
            .accessibilityLabel("Priority for \(node.name)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(node.name)
    }
}

/// Connected peers.
struct TorrentPeersTab: View {
    let viewModel: TorrentDetailViewModel
    let showFullIPs: Bool

    var body: some View {
        let peers = viewModel.peers
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.l) {
                Text("\(peers.count) connection\(peers.count == 1 ? "" : "s")")
                Text("Seeders: \(peers.filter(\.isSeed).count)")
                Text("Leechers: \(peers.filter { !$0.isSeed }.count)")
                if let s = viewModel.row?.stats, s.totalSeeds >= 0 || s.totalPeers >= 0 {
                    Text("Swarm: \(max(0, s.totalSeeds)) seeds, \(max(0, s.totalPeers)) peers")
                }
                Spacer()
                if !showFullIPs {
                    Label("Addresses masked", systemImage: "eye.slash")
                        .help("Turn on “Show peer IP addresses” in Settings > Privacy to see full addresses.")
                }
            }
            .font(Typography.caption)
            .foregroundStyle(Palette.secondaryLabel)
            .padding(Spacing.s)
            TabStateWrapper(isLoaded: viewModel.loadedTabs.contains(.peers), error: viewModel.errors[.peers],
                            isEmpty: peers.isEmpty, emptyTitle: "No Peers",
                            emptyMessage: "Nexus isn't connected to any peers for this torrent right now.") {
                Table(peers) {
                    TableColumn("Address") { p in
                        Text(PeerAddressFormatter.display(p.ip, reveal: showFullIPs)).font(Typography.monoCaption)
                    }
                    TableColumn("Port") { p in Text("\(p.port)").font(Typography.monoCaption) }
                        .width(50)
                    TableColumn("Client") { p in Text(p.client).lineLimit(1) }
                    TableColumn("Flags") { p in Text(p.flags).font(Typography.monoCaption).help(Self.flagsHelp(p)) }
                        .width(60)
                    TableColumn("Source") { p in Text(p.source) }
                        .width(60)
                    TableColumn("Progress") { p in Text(Formatting.percent(p.progress)).font(Typography.numeric) }
                        .width(60)
                    TableColumn("Down") { p in Text(Formatting.speed(Double(p.downloadRate))).font(Typography.numeric) }
                    TableColumn("Up") { p in Text(Formatting.speed(Double(p.uploadRate))).font(Typography.numeric) }
                    TableColumn("Downloaded") { p in Text(Formatting.bytes(p.totalDownloaded)).font(Typography.numeric) }
                    TableColumn("Uploaded") { p in Text(Formatting.bytes(p.totalUploaded)).font(Typography.numeric) }
                }
            }
        }
    }

    static func flagsHelp(_ p: TorrentPeerInfo) -> String {
        [p.connectionType.rawValue.uppercased(), p.isEncrypted ? "encrypted" : "plaintext",
         p.isIncoming ? "incoming" : "outgoing", p.isSeed ? "seed" : "leecher"].joined(separator: ", ")
    }
}

/// Trackers with announce status; adding trackers is disabled for private torrents.
struct TorrentTrackersTab: View {
    let model: AppModel
    let viewModel: TorrentDetailViewModel

    var body: some View {
        let trackers = viewModel.trackers
        let allowed = viewModel.addTrackersAllowed()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(trackers.count) tracker\(trackers.count == 1 ? "" : "s")")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
                Spacer()
                if !allowed {
                    Text("Private torrents can only use their own trackers.")
                        .font(Typography.caption)
                        .foregroundStyle(Palette.secondaryLabel)
                }
                Button("Add Trackers…") { model.coordinator.present(.addTrackers(viewModel.torrentID)) }
                    .disabled(!allowed)
                    .controlSize(.small)
            }
            .padding(Spacing.s)
            TabStateWrapper(isLoaded: viewModel.loadedTabs.contains(.trackers), error: viewModel.errors[.trackers],
                            isEmpty: trackers.isEmpty, emptyTitle: "No Trackers",
                            emptyMessage: "This torrent relies on DHT and peer exchange.") {
                Table(trackers) {
                    TableColumn("URL") { t in Text(t.url).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                    TableColumn("Tier") { t in Text("\(t.tier)").font(Typography.numeric) }
                        .width(40)
                    TableColumn("Status") { t in TrackerStatusText(status: t.status) }
                        .width(90)
                    TableColumn("Message") { t in Text(t.message ?? "").lineLimit(1).help(t.message ?? "") }
                    TableColumn("Seeds") { t in Text(t.seeds.map(String.init) ?? "—").font(Typography.numeric) }
                        .width(50)
                    TableColumn("Peers") { t in Text(t.peers.map(String.init) ?? "—").font(Typography.numeric) }
                        .width(50)
                    TableColumn("Next Announce") { t in
                        if let next = t.nextAnnounce, next > Date() {
                            Text(next, style: .relative).font(Typography.caption)
                        } else {
                            Text("—").font(Typography.caption)
                        }
                    }
                }
            }
        }
    }
}

struct TrackerStatusText: View {
    let status: TrackerStatus
    var body: some View {
        let (title, tone): (String, StatusTone) = {
            switch status {
            case .notContacted: return ("Not contacted", .neutral)
            case .updating: return ("Updating", .info)
            case .working: return ("Working", .success)
            case .error: return ("Error", .error)
            case .disabled: return ("Disabled", .neutral)
            }
        }()
        Text(title).foregroundStyle(tone.color).font(Typography.caption)
    }
}

/// Piece map with counts and availability.
struct TorrentPiecesTab: View {
    let viewModel: TorrentDetailViewModel

    var body: some View {
        TabStateWrapper(isLoaded: viewModel.loadedTabs.contains(.pieces), error: viewModel.errors[.pieces],
                        isEmpty: (viewModel.pieces?.pieceCount ?? 0) == 0, emptyTitle: "No Pieces Yet",
                        emptyMessage: "Pieces appear after the torrent's metadata has been received.") {
            if let map = viewModel.pieces {
                let counts = PieceMapLayout.counts(for: map)
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        HStack(spacing: Spacing.l) {
                            Text("\(map.pieceCount) pieces")
                            Text("Have \(counts.have)")
                            Text("Downloading \(counts.downloading)")
                            Text("Missing \(counts.missing)")
                            if let avail = Self.availabilitySummary(map.availability) {
                                Text(avail)
                            }
                        }
                        .font(Typography.caption)
                        .foregroundStyle(Palette.secondaryLabel)
                        PieceMapView(map: map, height: 180)
                        PieceMapLegend()
                    }
                    .padding(Spacing.l)
                }
            }
        }
    }

    static func availabilitySummary(_ values: [Int]) -> String? {
        guard let minimum = values.min() else { return nil }
        let average = Double(values.reduce(0, +)) / Double(values.count)
        return String(format: "Availability min %d · avg %.1f", minimum, average)
    }
}
