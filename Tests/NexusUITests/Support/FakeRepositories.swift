import Foundation
@testable import NexusCore

/// Settings repository that records every save.
actor RecordingSettingsRepository: SettingsRepository {
    private var stored: AppSettings
    private(set) var saves: [AppSettings] = []
    var failSaves = false

    init(_ settings: AppSettings = .default) { stored = settings }

    func load() async throws -> AppSettings { stored }
    func save(_ settings: AppSettings) async throws {
        if failSaves { throw NexusError.database("simulated save failure") }
        stored = settings
        saves.append(settings)
    }
    func setFailSaves(_ value: Bool) { failSaves = value }
    var current: AppSettings { stored }
}

actor FakeCategoryRepository: CategoryRepository {
    private var categories: [DownloadCategory] = CategoryClassifier.builtIn
    private var nextID: Int64 = 100

    func fetchAll() async throws -> [DownloadCategory] { categories }
    func save(_ category: DownloadCategory) async throws -> DownloadCategory {
        var c = category
        if c.id == 0 {
            c.id = nextID
            nextID += 1
            categories.append(c)
        } else if let i = categories.firstIndex(where: { $0.id == c.id }) {
            categories[i] = c
        }
        return c
    }
    func delete(id: Int64) async throws {
        guard let c = categories.first(where: { $0.id == id }), !c.isBuiltIn else {
            throw NexusError.invalidArgument("built-in")
        }
        categories.removeAll { $0.id == id }
    }
}

actor FakeQueueRepository: QueueRepository {
    private var queues: [DownloadQueueInfo] = [
        DownloadQueueInfo(id: 1, name: "Main Queue", maxConcurrent: 3, isDefault: true, sortOrder: 0),
        DownloadQueueInfo(id: 2, name: "Night", maxConcurrent: 1, isDefault: false, isRunning: false, sortOrder: 1),
    ]
    private var nextID: Int64 = 10
    private(set) var saved: [DownloadQueueInfo] = []

    func fetchAll() async throws -> [DownloadQueueInfo] { queues }
    func fetchDefault() async throws -> DownloadQueueInfo {
        guard let q = queues.first(where: \.isDefault) else { throw NexusError.notFound("default queue") }
        return q
    }
    func save(_ queue: DownloadQueueInfo) async throws -> DownloadQueueInfo {
        var q = queue
        if q.id == 0 {
            q.id = nextID
            nextID += 1
            queues.append(q)
        } else if let i = queues.firstIndex(where: { $0.id == q.id }) {
            queues[i] = q
        }
        saved.append(q)
        return q
    }
    func delete(id: Int64) async throws { queues.removeAll { $0.id == id && !$0.isDefault } }
}

actor FakeScheduleRepository: ScheduleRepository {
    private var schedules: [DownloadSchedule] = []
    private var nextID: Int64 = 1

    func fetchAll() async throws -> [DownloadSchedule] { schedules }
    func save(_ schedule: DownloadSchedule) async throws -> DownloadSchedule {
        var s = schedule
        if s.id == 0 {
            s.id = nextID
            nextID += 1
            schedules.append(s)
        } else if let i = schedules.firstIndex(where: { $0.id == s.id }) {
            schedules[i] = s
        }
        return s
    }
    func delete(id: Int64) async throws { schedules.removeAll { $0.id == id } }
}

actor FakeHistoryRepository: HistoryRepository {
    private var entries: [HistoryEntry]
    private(set) var purgedBefore: [Date] = []
    private(set) var clearCount = 0

    init(entries: [HistoryEntry] = []) { self.entries = entries }

    func append(_ entry: HistoryEntry) async throws { entries.append(entry) }
    func fetchRecent(limit: Int) async throws -> [HistoryEntry] { Array(entries.prefix(limit)) }
    func fetch(downloadID: UUID) async throws -> [HistoryEntry] { entries.filter { $0.downloadID == downloadID } }
    func fetch(torrentID: UUID) async throws -> [HistoryEntry] { entries.filter { $0.torrentID == torrentID } }
    func purge(olderThan date: Date) async throws { purgedBefore.append(date) }
    func clear() async throws {
        clearCount += 1
        entries.removeAll()
    }
    func delete(ids: [Int64]) async throws { entries.removeAll { ids.contains($0.id) } }
    func completionStats() async throws -> (count: Int, bytes: Int64) { (3, 3_000_000) }
    func dailyCompletedBytes(days: Int) async throws -> [(day: Date, bytes: Int64)] {
        let today = Calendar.current.startOfDay(for: Date())
        return (0..<days).reversed().map { offset in
            (Calendar.current.date(byAdding: .day, value: -offset, to: today) ?? today, Int64((offset % 5) * 1_000_000))
        }
    }
}

actor FakeBrowserController: BrowserIntegrationControlling {
    nonisolated let mediaBroadcaster = EventBroadcaster<[MediaCandidate]>()
    private var stateMap: [BrowserKind: BrowserIntegrationState] = [
        .chrome: BrowserIntegrationState(browser: .chrome, isEnabled: true, isHostInstalled: true,
                                         extensionVersion: "1.0.0", lastSeenAt: Date()),
        .firefox: BrowserIntegrationState(browser: .firefox, isEnabled: false),
        .safari: BrowserIntegrationState(browser: .safari, isEnabled: true),
    ]
    private var media: [MediaCandidate] = []
    private(set) var calls: [String] = []

    func states() async -> [BrowserIntegrationState] { BrowserKind.allCases.compactMap { stateMap[$0] } }
    func installHost(for browser: BrowserKind) async throws {
        calls.append("install:\(browser.rawValue)")
        stateMap[browser]?.isHostInstalled = true
    }
    func uninstallHost(for browser: BrowserKind) async throws {
        calls.append("uninstall:\(browser.rawValue)")
        stateMap[browser]?.isHostInstalled = false
    }
    func setEnabled(_ browser: BrowserKind, enabled: Bool) async throws {
        calls.append("enabled:\(browser.rawValue):\(enabled)")
        stateMap[browser]?.isEnabled = enabled
    }
    nonisolated func extensionDirectory(for browser: BrowserKind) -> URL? { nil }
    func isListening() async -> Bool { true }
    func detectedMedia() async -> [MediaCandidate] { media }
    nonisolated func mediaEvents() -> AsyncStream<[MediaCandidate]> { mediaBroadcaster.stream() }
    func clearDetectedMedia() async { media.removeAll() }
}

struct FakeMediaInspector: MediaInspecting {
    var variants: [MediaVariant] = []
    var error: NexusError?

    func classify(url: URL, mimeType: String?) -> MediaKind? { .hls }
    func inspect(url: URL, headers: [HTTPHeader]) async throws -> [MediaVariant] {
        if let error { throw error }
        return variants
    }
}

actor FakeDatabase: DatabaseMaintenance {
    private(set) var calls: [String] = []
    func backup(to url: URL) async throws { calls.append("backup") }
    func restore(from url: URL) async throws { calls.append("restore") }
    func integrityCheck() async throws -> String { calls.append("integrity"); return "ok" }
    func vacuum() async throws { calls.append("vacuum") }
    func databaseSizeBytes() async -> Int64 { 4096 }
    func appliedMigrations() async throws -> [String] { ["v1_initial", "v2_torrents"] }
}

struct FakeArchiveExtractor: ArchiveExtracting {
    func extractZip(_ archive: URL, to directory: URL) async throws -> [URL] { [] }
}

struct FakeHasher: FileHashing {
    func sha256(of url: URL, progress: (@Sendable (Int64) -> Void)?) async throws -> String { String(repeating: "0", count: 64) }
}

actor FakeUpdater: UpdateChecking {
    nonisolated let isAvailable: Bool
    private(set) var automaticChecks: [Bool] = []
    private(set) var checkCount = 0

    init(isAvailable: Bool) { self.isAvailable = isAvailable }
    func checkForUpdates() async { checkCount += 1 }
    func setAutomaticChecks(_ enabled: Bool) async { automaticChecks.append(enabled) }
}
