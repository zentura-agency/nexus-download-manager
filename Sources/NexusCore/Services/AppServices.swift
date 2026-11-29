import Foundation

/// Composition contract handed to the presentation layer. The executable target's
/// `DependencyContainer` builds the concrete implementations; the UI depends only on
/// these protocols, which keeps views and view models independently testable.
public struct AppServices: Sendable {
    public let paths: AppPaths
    public let settings: SettingsService
    public let downloads: any DownloadEngine
    public let torrents: any TorrentEngine
    public let scheduler: any DownloadScheduling
    public let categories: any CategoryRepository
    public let queues: any QueueRepository
    public let schedules: any ScheduleRepository
    public let history: any HistoryRepository
    public let browser: any BrowserIntegrationControlling
    public let media: any MediaInspecting
    public let database: any DatabaseMaintenance
    public let archives: any ArchiveExtracting
    public let hasher: any FileHashing
    public let updater: any UpdateChecking
    /// Site videos (YouTube, Dailymotion, Facebook, Instagram, X): reads qualities through the
    /// separately installed site engine. Nil when the app is built without it (tests).
    public let siteMedia: (any SiteMediaResolving)?
    /// Installs, updates and reports the site tools (yt-dlp, Deno, ffmpeg).
    public let siteTools: (any SiteToolStatusProviding)?
    /// Lists the file links of a web page (Batch Download's "Find Files on This Page").
    public let linkGrabber: (any PageLinkGrabbing)?
    /// Checks downloaded programs and archives (Gatekeeper, signature, ClamAV when installed).
    public let safetyChecker: (any FileSafetyChecking)?

    public init(paths: AppPaths, settings: SettingsService, downloads: any DownloadEngine,
                torrents: any TorrentEngine, scheduler: any DownloadScheduling,
                categories: any CategoryRepository, queues: any QueueRepository,
                schedules: any ScheduleRepository, history: any HistoryRepository,
                browser: any BrowserIntegrationControlling, media: any MediaInspecting,
                database: any DatabaseMaintenance, archives: any ArchiveExtracting,
                hasher: any FileHashing, updater: any UpdateChecking,
                siteMedia: (any SiteMediaResolving)? = nil, siteTools: (any SiteToolStatusProviding)? = nil,
                linkGrabber: (any PageLinkGrabbing)? = nil, safetyChecker: (any FileSafetyChecking)? = nil) {
        self.paths = paths
        self.settings = settings
        self.downloads = downloads
        self.torrents = torrents
        self.scheduler = scheduler
        self.categories = categories
        self.queues = queues
        self.schedules = schedules
        self.history = history
        self.browser = browser
        self.media = media
        self.database = database
        self.archives = archives
        self.hasher = hasher
        self.updater = updater
        self.siteMedia = siteMedia
        self.siteTools = siteTools
        self.linkGrabber = linkGrabber
        self.safetyChecker = safetyChecker
    }
}

/// Process resource sampling (memory, CPU, threads) for the Statistics screen.
public struct ResourceSample: Sendable, Hashable {
    public var residentBytes: Int64
    public var cpuPercent: Double
    public var threadCount: Int
    public var timestamp: Date
}

public enum ProcessResourceMonitor {
    /// Samples the current process. CPU% is computed from total thread CPU time since the
    /// previous sample stored in `previous` (pass the last returned state back in).
    public static func sample(previous: (cpuTime: Double, wall: TimeInterval)?) -> (ResourceSample, (cpuTime: Double, wall: TimeInterval)) {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        let resident = kr == KERN_SUCCESS ? Int64(info.resident_size) : 0
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
        let wall = MonotonicClock.now()
        var pct = 0.0
        if let p = previous, wall > p.wall {
            pct = max(0, (cpu - p.cpuTime) / (wall - p.wall) * 100)
        }
        var threadList: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        var threads = 0
        if task_threads(mach_task_self_, &threadList, &threadCount) == KERN_SUCCESS, let list = threadList {
            threads = Int(threadCount)
            let size = vm_size_t(MemoryLayout<thread_t>.stride * Int(threadCount))
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), size)
        }
        return (ResourceSample(residentBytes: resident, cpuPercent: pct, threadCount: threads, timestamp: Date()), (cpu, wall))
    }
}
