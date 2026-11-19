import SwiftUI
import AppKit
import NexusCore

/// Overview of current transfer activity.
struct DashboardView: View {
    let model: AppModel
    @ViewState private var viewModel: DashboardViewModel
    @ViewState private var selection: Set<Int64>
    @ViewState private var confirmClear: Bool

    init(model: AppModel) {
        self.model = model
        _viewModel = ViewState(initialValue: DashboardViewModel(model: model))
        _selection = ViewState(initialValue: [])
        _confirmClear = ViewState(initialValue: false)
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
                        if !selection.isEmpty {
                            Button("Remove Selected (\(selection.count))", role: .destructive) {
                                let ids = selection
                                selection = []
                                Task { await viewModel.model.removeHistory(ids: ids) }
                            }
                            .help("Remove the selected entries from Recent Activity. Downloads and files are kept.")
                        }
                        Button("Clear All", role: .destructive) { confirmClear = true }
                            .disabled(viewModel.recentActivity.isEmpty)
                            .help("Remove every Recent Activity entry. Downloads and files are kept.")
                        Button {
                            Task { await viewModel.refresh() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .labelStyle(.iconOnly)
                        .help("Refresh recent activity")
                    }
                    RecentActivityList(entries: viewModel.recentActivity, selection: $selection) { ids in
                        selection.subtract(ids)
                        Task { await viewModel.model.removeHistory(ids: ids) }
                    }
                    .confirmationDialog("Clear all recent activity?", isPresented: $confirmClear) {
                        Button("Clear All", role: .destructive) {
                            selection = []
                            Task { await viewModel.model.clearHistory() }
                        }
                    } message: {
                        Text("Only the activity list is cleared. Your downloads and files are not changed.")
                    }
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
    @Binding var selection: Set<Int64>
    var onRemove: (Set<Int64>) -> Void = { _ in }
    @ViewState private var anchor: Int64?

    init(entries: [HistoryEntry], selection: Binding<Set<Int64>>, onRemove: @escaping (Set<Int64>) -> Void = { _ in }) {
        self.entries = entries
        _selection = selection
        self.onRemove = onRemove
        _anchor = ViewState(initialValue: nil)
    }

    /// Click selects one row, ⌘-click adds or removes a row, ⇧-click selects a range.
    static func select(_ id: Int64, in ids: [Int64], current: Set<Int64>, anchor: Int64?,
                       command: Bool, shift: Bool) -> Set<Int64> {
        if shift, let anchor, let a = ids.firstIndex(of: anchor), let b = ids.firstIndex(of: id) {
            return current.union(ids[min(a, b)...max(a, b)])
        }
        if command { return current.contains(id) ? current.subtracting([id]) : current.union([id]) }
        return current == [id] ? [] : [id]
    }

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
                        .padding(.horizontal, Spacing.xxs)
                        .background(selection.contains(entry.id) ? Palette.accent.opacity(0.22) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            let flags = NSEvent.modifierFlags
                            selection = Self.select(entry.id, in: entries.map(\.id), current: selection, anchor: anchor,
                                                    command: flags.contains(.command), shift: flags.contains(.shift))
                            anchor = entry.id
                        }
                        .contextMenu {
                            let targets = selection.contains(entry.id) ? selection : [entry.id]
                            Button(targets.count > 1 ? "Remove \(targets.count) Entries" : "Remove from Recent Activity",
                                   role: .destructive) { onRemove(targets) }
                        }
                        .accessibilityAddTraits(selection.contains(entry.id) ? .isSelected : [])
                        .accessibilityAction(named: "Remove from Recent Activity") { onRemove([entry.id]) }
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
