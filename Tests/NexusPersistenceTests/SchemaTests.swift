import Foundation
import GRDB
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("Schema and migrations")
struct SchemaTests {
    @Test("Fresh file database is migrated, WAL, foreign keys on, synchronous NORMAL")
    func freshFileDatabase() async throws {
        let dir = try TempDirectory()
        let db = try DatabaseManager.open(at: dir.file("nexus.sqlite"))
        #expect(try await db.journalMode() == "wal")
        #expect(try await db.foreignKeysEnabled())
        let synchronous = try await db.writer.writeWithoutTransaction { db in
            try Int.fetchOne(db, sql: "PRAGMA synchronous")
        }
        #expect(synchronous == 1) // NORMAL
        let maintenance = DatabaseMaintenanceService(database: db)
        #expect(try await maintenance.appliedMigrations() == DatabaseSchema.migrationIdentifiers)
        let grdb = try db.rawRead { try String.fetchAll($0, sql: "SELECT identifier FROM grdb_migrations") }
        #expect(grdb == DatabaseSchema.migrationIdentifiers)
    }

    @Test("Reopening a file database is idempotent and keeps data")
    func idempotentReopen() async throws {
        let dir = try TempDirectory()
        let path = dir.file("nexus.sqlite")
        let item = Fixtures.minimalDownload()
        do {
            let first = try DatabaseManager.open(at: path)
            try await GRDBDownloadRepository(database: first).insert(item)
        }
        let second = try DatabaseManager.open(at: path)
        let third = try DatabaseManager.open(at: path)
        #expect(try await GRDBDownloadRepository(database: second).fetch(id: item.id) == item)
        #expect(try await GRDBDownloadRepository(database: third).fetchAll().count == 1)
        let rows = try second.rawRead { try Row.fetchAll($0, sql: "SELECT identifier, applied_at FROM schema_migrations") }
        #expect(rows.count == 2) // v1_initial + v2_site_kind, each recorded once
        #expect(try rows.first?.value("identifier") as String? == "v1_initial")
        #expect(try second.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM download_queue") } == 1)
        #expect(try second.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM download_categories") } == 6)
    }

    @Test("schema_migrations rows have identifier and applied_at")
    func schemaMigrationsRows() async throws {
        let db = try DatabaseManager.inMemory()
        let rows = try db.rawRead { try Row.fetchAll($0, sql: "SELECT * FROM schema_migrations ORDER BY rowid") }
        #expect(rows.count == DatabaseSchema.currentVersion)
        let first = try #require(rows.first)
        let applied: Double = try first.value("applied_at")
        #expect(abs(Date(timeIntervalSinceReferenceDate: applied).timeIntervalSinceNow) < 60)
    }

    @Test("All required tables exist")
    func tablesExist() throws {
        let db = try DatabaseManager.inMemory()
        let tables = Set(try db.rawRead { try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") })
        for table in DatabaseSchema.allTables {
            #expect(tables.contains(table), "missing table \(table)")
        }
        #expect(DatabaseSchema.allTables.count == 16)
    }

    @Test("Required indexes exist on the right leading columns")
    func indexesExist() throws {
        let db = try DatabaseManager.inMemory()
        let required: [(table: String, column: String, unique: Bool)] = [
            ("downloads", "status", false), ("downloads", "created_at", false), ("downloads", "category_id", false),
            ("downloads", "url", false), ("downloads", "queue_id", false),
            ("download_segments", "download_id", false), ("torrents", "info_hash", true),
            ("torrent_files", "torrent_id", false), ("torrent_trackers", "torrent_id", false),
            ("download_history", "created_at", false),
        ]
        try db.rawRead { conn in
            for requirement in required {
                let indexes = try conn.indexes(on: requirement.table)
                let match = indexes.first { $0.columns.first == requirement.column && (!requirement.unique || $0.isUnique) }
                #expect(match != nil, "no index on \(requirement.table)(\(requirement.column))")
            }
            let named = Set(try String.fetchAll(conn, sql: "SELECT name FROM sqlite_master WHERE type = 'index'"))
            for name in [DatabaseSchema.Index.downloadsStatus, DatabaseSchema.Index.downloadsCreatedAt,
                         DatabaseSchema.Index.downloadsCategoryID, DatabaseSchema.Index.downloadSegmentsDownloadID,
                         DatabaseSchema.Index.torrentsInfoHash, DatabaseSchema.Index.torrentFilesTorrentID,
                         DatabaseSchema.Index.torrentTrackersTorrentID, DatabaseSchema.Index.downloadsURL,
                         DatabaseSchema.Index.downloadsQueuePosition, DatabaseSchema.Index.downloadHistoryCreatedAt] {
                #expect(named.contains(name), "missing index \(name)")
            }
        }
    }

    @Test("Seed data: built-in categories, default queue, browsers")
    func seedData() async throws {
        let db = try DatabaseManager.inMemory()
        let categories = try await GRDBCategoryRepository(database: db).fetchAll()
        #expect(categories == CategoryClassifier.builtIn)
        let queue = try await GRDBQueueRepository(database: db).fetchDefault()
        #expect(queue.name == "Main Queue")
        #expect(queue.isDefault && queue.isRunning && queue.maxConcurrent == 4)
        let browsers = try await GRDBBrowserIntegrationRepository(database: db).fetchAll()
        #expect(browsers.map(\.browser) == [.chrome, .firefox, .safari])
        #expect(browsers.allSatisfy { $0.isEnabled && !$0.isHostInstalled })
    }

    @Test("Foreign keys: segment for unknown download fails")
    func foreignKeyRejectsOrphanSegment() async throws {
        let db = try DatabaseManager.inMemory()
        #expect(throws: (any Error).self) {
            try db.writer.write { conn in
                try conn.execute(sql: """
                    INSERT INTO download_segments (download_id, segment_index, start_offset, end_offset, downloaded)
                    VALUES ('00000000-0000-0000-0000-000000000000', 0, 0, 10, 0)
                    """)
            }
        }
        let repo = GRDBDownloadRepository(database: db)
        let orphan = UUID()
        await #expect(throws: NexusError.notFound("download \(orphan.uuidString)")) {
            try await repo.replaceSegments([DownloadSegment(downloadID: orphan, index: 0, start: 0, end: 9)], for: orphan)
        }
    }

    @Test("Deleting a download cascades segments and headers; history survives")
    func cascadeDelete() async throws {
        let db = try DatabaseManager.inMemory()
        let repo = GRDBDownloadRepository(database: db)
        let item = Fixtures.fullDownload()
        try await repo.insert(item)
        try await repo.replaceSegments([DownloadSegment(downloadID: item.id, index: 0, start: 0, end: 99)], for: item.id)
        try await repo.replaceHeaders([HTTPHeader(name: "Accept", value: "*/*")], for: item.id)
        try await GRDBHistoryRepository(database: db).append(HistoryEntry(downloadID: item.id, kind: .added, title: "x"))
        try await repo.delete(id: item.id)
        let counts = try db.rawRead { conn in
            (try Int.fetchOne(conn, sql: "SELECT COUNT(*) FROM download_segments") ?? -1,
             try Int.fetchOne(conn, sql: "SELECT COUNT(*) FROM download_headers") ?? -1,
             try Int.fetchOne(conn, sql: "SELECT COUNT(*) FROM download_history") ?? -1)
        }
        #expect(counts.0 == 0)
        #expect(counts.1 == 0)
        #expect(counts.2 == 1)
    }

    @Test("CHECK constraints accept every current enum case and reject unknown values")
    func checkConstraintsMatchEnums() async throws {
        let db = try DatabaseManager.inMemory()
        let repo = GRDBDownloadRepository(database: db)
        for kind in DownloadKind.allCases {
            for status in DownloadStatus.allCases {
                var item = Fixtures.minimalDownload(status: status)
                item.kind = kind
                try await repo.insert(item)
            }
        }
        for source in [DownloadSource.manual, .batch, .browser, .media, .clipboard, .urlScheme] {
            var item = Fixtures.minimalDownload()
            item.source = source
            try await repo.insert(item)
        }
        let torrents = GRDBTorrentRepository(database: db)
        for (i, state) in TorrentState.allCases.enumerated() {
            var t = Fixtures.minimalTorrent(seed: 1000 + i)
            t.state = state
            try await torrents.insert(t)
        }
        let history = GRDBHistoryRepository(database: db)
        for kind in HistoryEventKind.allCases {
            try await history.append(HistoryEntry(kind: kind, title: kind.rawValue))
        }
        let schedules = GRDBScheduleRepository(database: db)
        for action in PostCompletionAction.allCases {
            try await schedules.save(DownloadSchedule(id: 0, name: action.rawValue, startMinute: 60, postCompletionAction: action))
        }
        #expect(throws: (any Error).self) {
            try db.writer.write { conn in
                try conn.execute(sql: "UPDATE downloads SET status = 'bogus'")
            }
        }
    }

    @Test("A corrupted enum value surfaces as NexusError.database, not a crash")
    func corruptedRowThrows() async throws {
        let db = try DatabaseManager.inMemory()
        let repo = GRDBDownloadRepository(database: db)
        let item = Fixtures.minimalDownload()
        try await repo.insert(item)
        try await db.writer.write { conn in
            try conn.execute(sql: "PRAGMA ignore_check_constraints = ON")
            try conn.execute(sql: "UPDATE downloads SET id = 'not-a-uuid'")
            try conn.execute(sql: "PRAGMA ignore_check_constraints = OFF")
        }
        await #expect(throws: NexusError.self) { _ = try await repo.fetchAll() }
    }

    @Test("Opening a database migrated by a newer build is refused")
    func newerDatabaseRefused() async throws {
        let dir = try TempDirectory()
        let path = dir.file("nexus.sqlite")
        do {
            let db = try DatabaseManager.open(at: path)
            try await db.writer.write { try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('v99_future')") }
        }
        #expect(throws: NexusError.self) { _ = try DatabaseManager.open(at: path) }
    }

    @Test("Opening a non-database file fails with NexusError.database")
    func garbageFileRejected() throws {
        let dir = try TempDirectory()
        let path = dir.file("garbage.sqlite")
        try Data(repeating: 0x42, count: 8192).write(to: path)
        #expect(throws: NexusError.self) { _ = try DatabaseManager.open(at: path) }
    }
}
