import Foundation
import NexusCore

/// Status filter for the Downloads section of the sidebar.
enum DownloadFilter: String, CaseIterable, Hashable, Sendable {
    case all, downloading, queued, paused, completed, failed

    var title: String {
        switch self {
        case .all: return "All Downloads"
        case .downloading: return "Downloading"
        case .queued: return "Queued"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .failed: return "Failed"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "tray.full"
        case .downloading: return "arrow.down.circle"
        case .queued: return "clock"
        case .paused: return "pause.circle"
        case .completed: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        }
    }

    /// Whether a download with persisted `status` belongs to this filter.
    func matches(_ status: DownloadStatus) -> Bool {
        switch self {
        case .all: return true
        case .downloading: return status.isActive
        case .queued: return status == .queued || status == .created
        case .paused: return status == .paused
        case .completed: return status == .completed
        case .failed: return status == .failed || status == .cancelled
        }
    }
}

/// State filter for the BitTorrent section of the sidebar.
enum TorrentFilter: String, CaseIterable, Hashable, Sendable {
    case all, downloading, seeding, completed, paused

    var title: String {
        switch self {
        case .all: return "All Torrents"
        case .downloading: return "Downloading"
        case .seeding: return "Seeding"
        case .completed: return "Completed"
        case .paused: return "Paused"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "point.3.connected.trianglepath.dotted"
        case .downloading: return "arrow.down.circle"
        case .seeding: return "arrow.up.circle"
        case .completed: return "checkmark.circle"
        case .paused: return "pause.circle"
        }
    }

    func matches(state: TorrentState, isPaused: Bool) -> Bool {
        switch self {
        case .all: return true
        case .downloading:
            return !isPaused && [.downloading, .downloadingMetadata, .checkingFiles, .checkingResumeData, .queued, .added].contains(state)
        case .seeding: return !isPaused && state == .seeding
        case .completed: return state.isComplete
        case .paused: return isPaused || state == .paused
        }
    }
}

/// A destination in the main window's sidebar.
enum SidebarItem: Hashable, Sendable {
    case dashboard
    case downloads(DownloadFilter)
    case category(Int64)
    case manageCategories
    case torrents(TorrentFilter)
    case scheduler
    case statistics
    case browserIntegration

    func title(categories: [DownloadCategory]) -> String {
        switch self {
        case .dashboard: return "Dashboard"
        case .downloads(let f): return f.title
        case .category(let id): return categories.first { $0.id == id }?.name ?? "Category"
        case .manageCategories: return "Manage Categories"
        case .torrents(let f): return f.title
        case .scheduler: return "Scheduler"
        case .statistics: return "Statistics"
        case .browserIntegration: return "Browser Integration"
        }
    }

    func symbolName(categories: [DownloadCategory]) -> String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.33percent"
        case .downloads(let f): return f.symbolName
        case .category(let id): return categories.first { $0.id == id }?.symbolName ?? "folder"
        case .manageCategories: return "slider.horizontal.3"
        case .torrents(let f): return f.symbolName
        case .scheduler: return "calendar.badge.clock"
        case .statistics: return "chart.bar.xaxis"
        case .browserIntegration: return "puzzlepiece.extension"
        }
    }
}

/// Badge counts for the sidebar (pure computation, unit tested).
struct SidebarCounts: Equatable, Sendable {
    var downloads: [DownloadFilter: Int] = [:]
    var categories: [Int64: Int] = [:]
    var torrents: [TorrentFilter: Int] = [:]

    func count(for item: SidebarItem) -> Int? {
        switch item {
        case .downloads(let f): return downloads[f] ?? 0
        case .category(let id): return categories[id] ?? 0
        case .torrents(let f): return torrents[f] ?? 0
        case .dashboard, .manageCategories, .scheduler, .statistics, .browserIntegration: return nil
        }
    }

    /// Computes counts from persisted download items and torrent states.
    static func compute(downloads: [DownloadItem], torrents: [(state: TorrentState, isPaused: Bool)],
                        categories: [DownloadCategory]) -> SidebarCounts {
        var result = SidebarCounts()
        for f in DownloadFilter.allCases { result.downloads[f] = 0 }
        for f in TorrentFilter.allCases { result.torrents[f] = 0 }
        for c in categories { result.categories[c.id] = 0 }
        for item in downloads {
            for f in DownloadFilter.allCases where f.matches(item.status) {
                result.downloads[f, default: 0] += 1
            }
            result.categories[DownloadListViewModel.effectiveCategoryID(of: item, categories: categories), default: 0] += 1
        }
        for t in torrents {
            for f in TorrentFilter.allCases where f.matches(state: t.state, isPaused: t.isPaused) {
                result.torrents[f, default: 0] += 1
            }
        }
        return result
    }
}
