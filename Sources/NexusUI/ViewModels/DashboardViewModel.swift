import Foundation
import Observation
import NexusCore

/// Aggregate transfer metrics shown on the dashboard and in the menu bar (pure computation).
struct DashboardMetrics: Equatable, Sendable {
    var activeDownloads = 0
    var activeTorrents = 0
    /// HTTP/FTP/media download speed (bytes/s).
    var httpDownloadSpeed: Double = 0
    var torrentDownloadSpeed: Double = 0
    var uploadSpeed: Double = 0
    var completedCount = 0
    var remainingBytes: Int64 = 0
    /// Downloads waiting in queues plus queued torrents.
    var queuedCount = 0
    var connectedPeers = 0
    /// Open HTTP connections across all downloads.
    var activeConnections = 0

    var totalDownloadSpeed: Double { httpDownloadSpeed + torrentDownloadSpeed }
    var activeCount: Int { activeDownloads + activeTorrents }

    @MainActor
    static func compute(downloads: [DownloadRow], torrents: [TorrentRow]) -> DashboardMetrics {
        var m = DashboardMetrics()
        for row in downloads {
            let status = row.status
            if status.isActive {
                m.activeDownloads += 1
                m.httpDownloadSpeed += row.bytesPerSecond
                m.activeConnections += row.activeConnections
            }
            if status == .completed { m.completedCount += 1 }
            if status == .queued || status == .created { m.queuedCount += 1 }
            if !status.isFinished { m.remainingBytes += row.remainingBytes }
        }
        for row in torrents {
            if row.isActive { m.activeTorrents += 1 }
            if row.state.isComplete { m.completedCount += 1 } else { m.remainingBytes += row.remainingBytes }
            if row.state == .queued { m.queuedCount += 1 }
            m.torrentDownloadSpeed += Double(row.downloadRate)
            m.uploadSpeed += Double(row.uploadRate)
            m.connectedPeers += row.connectedPeers
        }
        return m
    }
}

/// Dashboard screen state: live metrics, recent activity and the network chart.
@MainActor @Observable
final class DashboardViewModel {
    let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    var metrics: DashboardMetrics {
        DashboardMetrics.compute(downloads: model.downloads.rows, torrents: model.torrents.rows)
    }

    var recentActivity: [HistoryEntry] { model.recentHistory }
    var samples: [SpeedSample] { model.speedHistory.samples }

    /// Reloads recent history from the repository.
    func refresh() async {
        await model.refreshHistory()
    }
}
