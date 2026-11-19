import SwiftUI
import Charts
import NexusCore

/// Historical and live statistics.
struct StatisticsView: View {
    let model: AppModel
    @ViewState private var vm: StatisticsViewModel

    init(model: AppModel) {
        self.model = model
        _vm = ViewState(initialValue: StatisticsViewModel(model: model))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                totals
                dailyChart
                live
            }
            .padding(Spacing.xl)
        }
        .navigationTitle("Statistics")
        .task { await vm.load() }
        .task { await vm.runLiveSampling() }
        .toolbar {
            Button {
                Task { await vm.load() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Reload statistics")
        }
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader("All Time")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: Spacing.m) /* W2: 3 columns at min width */], spacing: Spacing.m) {
                StatCard(title: "Completed Downloads", value: vm.completedCount.map(String.init) ?? "—",
                         systemImage: "checkmark.circle", tone: .success)
                StatCard(title: "Data Downloaded", value: Formatting.bytes(vm.completedBytes),
                         systemImage: "externaldrive", tone: .info)
                StatCard(title: "Last 30 Days", value: Formatting.bytes(vm.dailyTotal),
                         systemImage: "calendar", tone: .info)
            }
        }
    }

    private var dailyChart: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader("Completed per Day", subtitle: "Last 30 days")
            Group {
                if vm.isLoading && vm.daily.isEmpty {
                    LoadingStateView()
                } else if vm.daily.allSatisfy({ $0.bytes == 0 }) {
                    Text("Nothing completed in the last 30 days.")
                        .font(Typography.secondary)
                        .foregroundStyle(Palette.secondaryLabel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Chart(vm.daily) { d in
                        BarMark(x: .value("Day", d.day, unit: .day), y: .value("Bytes", d.bytes))
                            .foregroundStyle(StatusTone.info.color)
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine().foregroundStyle(Palette.separator)
                            AxisValueLabel {
                                if let v = value.as(Int64.self) { Text(Formatting.bytes(v)).font(Typography.caption) }
                            }
                        }
                    }
                    .accessibilityLabel("Bytes completed per day")
                }
            }
            .frame(height: 200)
            .padding(Spacing.m)
            .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Palette.separator))
        }
    }

    private var live: some View {
        let metrics = vm.metrics
        let session = vm.sessionStats
        return VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader("Live", subtitle: "Updated every second")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: Spacing.m)], spacing: Spacing.m) {
                StatCard(title: "Memory", value: vm.resources.map { Formatting.bytes($0.residentBytes) } ?? "—",
                         systemImage: "memorychip", tone: .neutral)
                StatCard(title: "CPU", value: vm.resources.map { String(format: "%.1f%%", $0.cpuPercent) } ?? "—",
                         systemImage: "cpu", tone: .neutral)
                StatCard(title: "Threads", value: vm.resources.map { "\($0.threadCount)" } ?? "—",
                         systemImage: "square.stack.3d.up", tone: .neutral)
                StatCard(title: "HTTP Connections", value: "\(metrics.activeConnections)",
                         systemImage: "point.3.filled.connected.trianglepath.dotted", tone: .info)
                StatCard(title: "Active Downloads", value: "\(metrics.activeDownloads)",
                         systemImage: "arrow.down.circle", tone: .info)
                StatCard(title: "Active Torrents", value: "\(metrics.activeTorrents)",
                         systemImage: "point.3.connected.trianglepath.dotted", tone: .seeding)
                StatCard(title: "Peers", value: "\(max(session.connectedPeers, metrics.connectedPeers))",
                         systemImage: "person.2", tone: .seeding)
                StatCard(title: "DHT Nodes", value: "\(session.dhtNodes)",
                         systemImage: "network", tone: .neutral)
                StatCard(title: "Listen Port", value: session.listenPort.map(String.init) ?? "—",
                         systemImage: "door.left.hand.open", tone: session.isListening ? .success : .warning,
                         footnote: session.isListening ? "Accepting connections" : "Not listening")
            }
        }
    }
}
