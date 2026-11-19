import Foundation
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("Categories, queues, schedules, history, browser integrations")
struct OrganizationRepositoryTests {
    let db: DatabaseManager

    init() throws {
        db = try DatabaseManager.inMemory()
    }

    // MARK: Categories

    @Test("Custom category round-trip, update, built-in flag immutable")
    func categoryRoundTrip() async throws {
        let repo = GRDBCategoryRepository(database: db)
        let saved = try await repo.save(DownloadCategory(id: 0, name: "Ebooks", symbolName: "book",
                                                         fileExtensions: [".EPUB", "mobi"], directory: "/tmp/ebooks",
                                                         isBuiltIn: true, sortOrder: 10))
        #expect(saved.id > CategoryClassifier.othersID)
        #expect(saved.isBuiltIn == false)
        #expect(saved.fileExtensions == ["epub", "mobi"])
        #expect(try await repo.fetchAll().last == saved)
        var edited = saved
        edited.directory = nil
        edited.name = "Books"
        try await repo.save(edited)
        #expect(try await repo.fetchAll().first { $0.id == saved.id } == edited)
        var builtIn = CategoryClassifier.builtIn[1]
        builtIn.directory = "/tmp/videos"
        builtIn.isBuiltIn = false
        let stored = try await repo.save(builtIn)
        #expect(stored.isBuiltIn && stored.directory == "/tmp/videos")
        await #expect(throws: NexusError.self) {
            try await repo.save(DownloadCategory(id: 0, name: "Videos", symbolName: "x", fileExtensions: [], isBuiltIn: false, sortOrder: 0))
        }
        await #expect(throws: NexusError.notFound("category 999")) {
            try await repo.save(DownloadCategory(id: 999, name: "Ghost", symbolName: "x", fileExtensions: [], isBuiltIn: false, sortOrder: 0))
        }
    }

    @Test("Built-in category delete is refused")
    func builtInDeleteRefused() async throws {
        let repo = GRDBCategoryRepository(database: db)
        for category in CategoryClassifier.builtIn {
            await #expect(throws: NexusError.self) { try await repo.delete(id: category.id) }
        }
        do {
            try await repo.delete(id: CategoryClassifier.programsID)
            Issue.record("expected invalidArgument")
        } catch let error as NexusError {
            guard case .invalidArgument = error else { Issue.record("unexpected \(error)"); return }
        }
        #expect(try await repo.fetchAll().count == 6)
    }

    @Test("Deleting a custom category moves its downloads and torrents to Others")
    func customDeleteReassigns() async throws {
        let repo = GRDBCategoryRepository(database: db)
        let custom = try await repo.save(DownloadCategory(id: 0, name: "Temp", symbolName: "t", fileExtensions: ["tmp"],
                                                          isBuiltIn: false, sortOrder: 9))
        var item = Fixtures.minimalDownload()
        item.categoryID = custom.id
        let downloads = GRDBDownloadRepository(database: db)
        try await downloads.insert(item)
        var torrent = Fixtures.minimalTorrent()
        torrent.categoryID = custom.id
        let torrents = GRDBTorrentRepository(database: db)
        try await torrents.insert(torrent)
        try await repo.delete(id: custom.id)
        #expect(try await downloads.fetch(id: item.id)?.categoryID == CategoryClassifier.othersID)
        #expect(try await torrents.fetch(id: torrent.id)?.categoryID == CategoryClassifier.othersID)
        #expect(try await repo.fetchAll().count == 6)
        try await repo.delete(id: 12_345)
    }

    // MARK: Queues

    @Test("Queue round-trip and default switching")
    func queueRoundTrip() async throws {
        let repo = GRDBQueueRepository(database: db)
        let main = try await repo.fetchDefault()
        let created = Date(timeIntervalSinceReferenceDate: 700_000_000.123456)
        let night = try await repo.save(DownloadQueueInfo(id: 0, name: "Night", maxConcurrent: 2, isDefault: false,
                                                          isRunning: false, sortOrder: 1, createdAt: created))
        #expect(night.id != 0)
        #expect(try await repo.fetchAll() == [main, night])
        var promoted = night
        promoted.isDefault = true
        try await repo.save(promoted)
        #expect(try await repo.fetchDefault().id == night.id)
        #expect(try await repo.fetchAll().filter(\.isDefault).count == 1)
        var demote = promoted
        demote.isDefault = false
        await #expect(throws: NexusError.self) { try await repo.save(demote) }
        await #expect(throws: NexusError.self) {
            try await repo.save(DownloadQueueInfo(id: 0, name: "Main Queue", maxConcurrent: 1, isDefault: false))
        }
        await #expect(throws: NexusError.self) {
            try await repo.save(DownloadQueueInfo(id: 0, name: "Zero", maxConcurrent: 0, isDefault: false))
        }
    }

    @Test("Default queue delete is refused; deleting a queue moves downloads to the default queue")
    func queueDelete() async throws {
        let repo = GRDBQueueRepository(database: db)
        let downloads = GRDBDownloadRepository(database: db)
        let main = try await repo.fetchDefault()
        await #expect(throws: NexusError.self) { try await repo.delete(id: main.id) }

        let other = try await repo.save(DownloadQueueInfo(id: 0, name: "Other", maxConcurrent: 1, isDefault: false))
        let inMain = (0..<2).map { Fixtures.minimalDownload(queueID: main.id, position: $0) }
        let inOther = (0..<3).map { Fixtures.minimalDownload(queueID: other.id, position: $0) }
        for item in inMain + inOther { try await downloads.insert(item) }
        let schedule = try await GRDBScheduleRepository(database: db)
            .save(DownloadSchedule(id: 0, name: "S", queueID: other.id, startMinute: 10))

        try await repo.delete(id: other.id)
        #expect(try await repo.fetchAll().map(\.id) == [main.id])
        let all = try await downloads.fetchAll()
        #expect(all.allSatisfy { $0.queueID == main.id })
        let ordered = all.sorted { $0.queuePosition < $1.queuePosition }.map(\.id)
        #expect(ordered == (inMain + inOther).map(\.id))
        #expect(Set(all.map(\.queuePosition)).count == 5)
        let schedules = try await GRDBScheduleRepository(database: db).fetchAll()
        #expect(schedules.first { $0.id == schedule.id }?.queueID == nil)
    }

    // MARK: Schedules

    @Test("Schedule round-trip with optional fields, update, delete, validation")
    func schedules() async throws {
        let repo = GRDBScheduleRepository(database: db)
        let queue = try await GRDBQueueRepository(database: db).fetchDefault()
        let full = try await repo.save(DownloadSchedule(id: 0, name: "Night", queueID: queue.id, isEnabled: false,
                                                        startMinute: 22 * 60, stopMinute: 6 * 60, weekdayMask: 0b0111110,
                                                        oneShotDate: Date(), postCompletionAction: .sleep,
                                                        bandwidthLimit: 1_000_000, lastRunAt: Date().addingTimeInterval(-5)))
        let minimal = try await repo.save(DownloadSchedule(id: 0, name: "Once", startMinute: 0, weekdayMask: 0,
                                                           oneShotDate: Date()))
        #expect(try await repo.fetchAll() == [minimal, full])
        var edited = full
        edited.stopMinute = nil
        edited.bandwidthLimit = nil
        try await repo.save(edited)
        #expect(try await repo.fetchAll().first { $0.id == full.id } == edited)
        try await repo.delete(id: minimal.id)
        #expect(try await repo.fetchAll() == [edited])
        await #expect(throws: NexusError.self) { try await repo.save(DownloadSchedule(id: 0, name: "Bad", startMinute: 1440)) }
        await #expect(throws: NexusError.self) { try await repo.save(DownloadSchedule(id: 0, name: "Bad", startMinute: 1, weekdayMask: 0)) }
        await #expect(throws: NexusError.self) { try await repo.save(DownloadSchedule(id: 0, name: "Bad", queueID: 404, startMinute: 1)) }
        await #expect(throws: NexusError.self) { try await repo.save(DownloadSchedule(id: 999, name: "Ghost", startMinute: 1)) }
    }

    // MARK: History

    @Test("History append, fetch, purge, clear and completion stats")
    func history() async throws {
        let repo = GRDBHistoryRepository(database: db)
        let downloadID = UUID()
        let torrentID = UUID()
        let base = Date().addingTimeInterval(-3600)
        let added = HistoryEntry(id: 77, downloadID: downloadID, kind: .added, title: "file.zip", detail: "from browser", createdAt: base)
        let done = HistoryEntry(downloadID: downloadID, kind: .completed, title: "file.zip", bytes: 1_000, createdAt: base.addingTimeInterval(60))
        let torrentDone = HistoryEntry(torrentID: torrentID, kind: .completed, title: "iso", bytes: 5_000, createdAt: base.addingTimeInterval(120))
        let failed = HistoryEntry(kind: .failed, title: "other", createdAt: base.addingTimeInterval(180))
        for e in [added, done, torrentDone, failed] { try await repo.append(e) }

        let byDownload = try await repo.fetch(downloadID: downloadID)
        #expect(byDownload.map(\.kind) == [.added, .completed])
        #expect(byDownload[0].id != 77)
        var expected = added
        expected.id = byDownload[0].id
        #expect(byDownload[0] == expected)
        #expect(try await repo.fetch(torrentID: torrentID).map(\.bytes) == [5_000])
        #expect(try await repo.fetchRecent(limit: 2).map(\.title) == ["other", "iso"])
        #expect(try await repo.fetchRecent(limit: 0).isEmpty)
        let stats = try await repo.completionStats()
        #expect(stats.count == 2 && stats.bytes == 6_000)

        try await repo.purge(olderThan: base.addingTimeInterval(90))
        #expect(try await repo.fetchRecent(limit: 10).count == 2)
        try await repo.clear()
        #expect(try await repo.fetchRecent(limit: 10).isEmpty)
        #expect(try await repo.completionStats().count == 0)
    }

    @Test("dailyCompletedBytes groups completed entries by local calendar day, oldest first")
    func dailyCompletedBytes() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let repo = GRDBHistoryRepository(database: db, calendar: calendar)
        let today = calendar.startOfDay(for: Date())
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let fiveAgo = try #require(calendar.date(byAdding: .day, value: -5, to: today))
        let entries = [
            HistoryEntry(kind: .completed, title: "a", bytes: 100, createdAt: today.addingTimeInterval(60)),
            HistoryEntry(kind: .completed, title: "b", bytes: 50, createdAt: today.addingTimeInterval(120)),
            HistoryEntry(kind: .completed, title: "c", bytes: 7, createdAt: yesterday.addingTimeInterval(20 * 3600)),
            HistoryEntry(kind: .failed, title: "d", bytes: 999, createdAt: yesterday.addingTimeInterval(3600)),
            HistoryEntry(kind: .completed, title: "e", bytes: 1_000, createdAt: fiveAgo.addingTimeInterval(10)),
        ]
        for e in entries { try await repo.append(e) }
        let days = try await repo.dailyCompletedBytes(days: 3)
        #expect(days.count == 3)
        #expect(days.map(\.day) == [try #require(calendar.date(byAdding: .day, value: -2, to: today)), yesterday, today])
        #expect(days.map(\.bytes) == [0, 7, 150])
        let week = try await repo.dailyCompletedBytes(days: 7)
        #expect(week.map(\.bytes).reduce(0, +) == 1_157)
        #expect(try await repo.dailyCompletedBytes(days: 0).isEmpty)
    }

    // MARK: Browser integrations

    @Test("Browser integration round-trip")
    func browserIntegrations() async throws {
        let repo = GRDBBrowserIntegrationRepository(database: db)
        let firefox = BrowserIntegrationState(browser: .firefox, isEnabled: false, isHostInstalled: true,
                                              extensionVersion: "1.2.3", lastSeenAt: Date())
        try await repo.save(firefox)
        let all = try await repo.fetchAll()
        #expect(all.count == 3)
        #expect(all[1] == firefox)
        var reset = firefox
        reset.extensionVersion = nil
        reset.lastSeenAt = nil
        try await repo.save(reset)
        #expect(try await repo.fetchAll()[1] == reset)
    }
}
