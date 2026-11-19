import Foundation
import Observation
import NexusCore

/// Bytes completed on one calendar day.
struct DailyBytes: Identifiable, Hashable, Sendable {
    var day: Date
    var bytes: Int64
    var id: Date { day }
}

/// Statistics screen: historical totals plus live process and transfer figures (1 Hz while visible).
@MainActor @Observable
final class StatisticsViewModel {
    let model: AppModel
    private(set) var completedCount: Int?
    private(set) var completedBytes: Int64?
    private(set) var daily: [DailyBytes] = []
    private(set) var resources: ResourceSample?
    private(set) var isLoading = false
    @ObservationIgnored private var previousCPU: (cpuTime: Double, wall: TimeInterval)?

    init(model: AppModel) {
        self.model = model
    }

    var metrics: DashboardMetrics { model.metrics }
    var sessionStats: TorrentSessionStats { model.sessionStats }
    var dailyTotal: Int64 { daily.reduce(0) { $0 + $1.bytes } }

    /// Loads completion statistics and the 30-day chart.
    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let stats = try await model.services.history.completionStats()
            completedCount = stats.count
            completedBytes = stats.bytes
            daily = try await model.services.history.dailyCompletedBytes(days: 30).map { DailyBytes(day: $0.day, bytes: $0.bytes) }
        } catch {
            model.coordinator.report(error, context: "Loading statistics")
        }
    }

    /// Samples process resources and session stats every second until cancelled.
    func runLiveSampling(interval: Duration = .seconds(1)) async {
        while !Task.isCancelled {
            sampleResources()
            model.sessionStats = await model.services.torrents.sessionStats()
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }

    func sampleResources() {
        let (sample, state) = ProcessResourceMonitor.sample(previous: previousCPU)
        previousCPU = state
        resources = sample
    }
}
