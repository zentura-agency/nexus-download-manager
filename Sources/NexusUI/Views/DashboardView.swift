import SwiftUI
import NexusCore

/// Overview of current transfer activity.
struct DashboardView: View {
    let model: AppModel
    @ViewState private var viewModel: DashboardViewModel

    init(model: AppModel) {
        self.model = model
        _viewModel = ViewState(initialValue: DashboardViewModel(model: model))
    }

    var body: some View {
        Group {
            if model.loadState != .loaded {
                LoadingStateView(message: "Loading dashboard…")
            } else {
                content
            }
        }
        .navigationTitle("Dashboard")
        .task { await viewModel.refresh() }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                MetricsGrid(metrics: viewModel.metrics)
                VStack(alignment: .leading, spacing: Spacing.s) {
                    SectionHeader("Network Activity", subtitle: "Last 2 minutes, sampled every second")
                    SpeedChart(samples: viewModel.samples, height: 180)
                        .padding(Spacing.m)
                        .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: Radius.m))
                        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Palette.separator))
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    SectionHeader("Recent Activity") {
                        Button {
                            Task { await viewModel.refresh() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .labelStyle(.iconOnly)
                        .help("Refresh recent activity")
                    }
                    RecentActivityList(entries: viewModel.recentActivity)
                }
            }
            .padding(Spacing.xl)
        }
    }
}

/// Grid of dashboard metric cards.
struct MetricsGrid: View {
    let metrics: DashboardMetrics

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: Spacing.m)], spacing: Spacing.m) {
            StatCard(title: "Active Downloads", value: "\(metrics.activeDownloads)",
                     systemImage: "arrow.down.circle", tone: .info)
            StatCard(title: "Active Torrents", value: "\(metrics.activeTorrents)",
                     systemImage: "point.3.connected.trianglepath.dotted", tone: .seeding)
            StatCard(title: "Download Speed", value: Formatting.speed(metrics.totalDownloadSpeed),
                     systemImage: "arrow.down", tone: .info,
                     footnote: "HTTP \(Formatting.speed(metrics.httpDownloadSpeed)) · BitTorrent \(Formatting.speed(metrics.torrentDownloadSpeed))")
            StatCard(title: "Upload Speed", value: Formatting.speed(metrics.uploadSpeed),
                     systemImage: "arrow.up", tone: .seeding)
            StatCard(title: "Completed", value: "\(metrics.completedCount)",
                     systemImage: "checkmark.circle", tone: .success)
            StatCard(title: "Remaining", value: Formatting.bytes(metrics.remainingBytes),
                     systemImage: "hourglass", tone: .neutral)
            StatCard(title: "In Queue", value: "\(metrics.queuedCount)",
                     systemImage: "list.number", tone: .neutral)
            StatCard(title: "Connected Peers", value: "\(metrics.connectedPeers)",
                     systemImage: "person.2", tone: .neutral)
        }
    }
}

/// History entries list used by the dashboard and torrent activity tab.
struct RecentActivityList: View {
    let entries: [HistoryEntry]

    var body: some View {
        if entries.isEmpty {
            Text("No activity yet. Added, completed and failed transfers appear here.")
                .font(Typography.secondary)
                .foregroundStyle(Palette.secondaryLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.m)
        } else {
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    HistoryRow(entry: entry)
                    if entry.id != entries.last?.id { Divider() }
                }
            }
            .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Palette.separator))
        }
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: Self.symbol(for: entry.kind))
                .foregroundStyle(Self.tone(for: entry.kind).color)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.title).lineLimit(1).truncationMode(.middle)
                if let detail = entry.detail, !detail.isEmpty {
                    Text(detail)
                        .font(Typography.caption)
                        .foregroundStyle(Palette.secondaryLabel)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Spacing.s)
            if let bytes = entry.bytes {
                Text(Formatting.bytes(bytes))
                    .font(Typography.monoCaption)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            Text(entry.createdAt, style: .relative)
                .font(Typography.caption)
                .foregroundStyle(Palette.secondaryLabel)
                .frame(minWidth: 80, alignment: .trailing)
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.kind.rawValue.capitalized): \(entry.title)")
    }

    static func symbol(for kind: HistoryEventKind) -> String {
        switch kind {
        case .added: return "plus.circle"
        case .started, .resumed: return "play.circle"
        case .paused: return "pause.circle"
        case .completed: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .cancelled: return "xmark.circle"
        case .removed: return "trash"
        case .verified: return "checkmark.shield"
        case .moved: return "folder"
        case .extracted: return "archivebox"
        }
    }

    static func tone(for kind: HistoryEventKind) -> StatusTone {
        switch kind {
        case .completed, .verified, .extracted: return .success
        case .failed: return .error
        case .paused: return .paused
        case .started, .resumed, .added: return .info
        case .cancelled, .removed, .moved: return .neutral
        }
    }
}

/// Hosts the countdown confirmation for scheduler post-completion actions.
struct ScheduledActionHost: View {
    let model: AppModel

    var body: some View {
        Color.clear
            .sheet(item: Binding(get: { model.pendingScheduledAction }, set: { _ in })) { pending in
                ScheduledActionConfirmationView(pending: pending,
                                                onCancel: { Task { await model.respondToScheduledAction(confirmed: false) } },
                                                onConfirm: { Task { await model.respondToScheduledAction(confirmed: true) } })
                    .interactiveDismissDisabled()
            }
    }
}

/// "Sleep in 42 seconds — Cancel / Do It Now" countdown.
struct ScheduledActionConfirmationView: View {
    let pending: PendingScheduledAction
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Label("Scheduled Action", systemImage: "moon.zzz")
                .font(Typography.screenTitle)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, Int(pending.deadline.timeIntervalSince(context.date).rounded()))
                Text("Your downloads have finished. Nexus will \(pending.action.displayName.lowercased()) in \(remaining) second\(remaining == 1 ? "" : "s") unless you cancel.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if pending.action == .sleep || pending.action == .shutdown {
                Text("macOS may ask you to allow Nexus to control System Events the first time.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            HStack {
                Spacer()
                Button("Do It Now", action: onConfirm)
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(Spacing.xl)
        .frame(width: 420)
    }
}
