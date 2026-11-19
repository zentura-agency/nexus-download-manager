import Foundation
import GRDB
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("DatabaseMaintenanceService")
struct MaintenanceTests {
    @Test("Backup -> modify -> restore yields the backed-up data and the live manager keeps working")
    func backupModifyRestore() async throws {
        let dir = try TempDirectory()
        let db = try DatabaseManager.open(at: dir.file("live.sqlite"))
        let downloads = GRDBDownloadRepository(database: db)
        let settings = GRDBSettingsRepository(database: db)
        let maintenance = DatabaseMaintenanceService(database: db)

        let kept = Fixtures.fullDownload()
        try await downloads.insert(kept)
        try await downloads.replaceSegments([DownloadSegment(downloadID: kept.id, index: 0, start: 0, end: 9, downloaded: 3)], for: kept.id)
        var original = AppSettings()
        original.general.theme = .dark
        try await settings.save(original)

        let backupURL = dir.file("Backups/nexus-backup.sqlite")
        try await maintenance.backup(to: backupURL)
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        #expect(!FileManager.default.fileExists(atPath: backupURL.path + "-wal"))
        let perms = try FileManager.default.attributesOfItem(atPath: backupURL.path)[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)

        // Modify the live database after the backup.
        let added = Fixtures.minimalDownload()
        try await downloads.insert(added)
        try await downloads.delete(id: kept.id)
        var changed = original
        changed.general.theme = .light
        try await settings.save(changed)
        // Keep a pooled reader warm so we can check it is not left on stale pages.
        #expect(try await downloads.fetchAll().map(\.id) == [added.id])

        try await maintenance.restore(from: backupURL)

        #expect(try await downloads.fetchAll().map(\.id) == [kept.id])
        #expect(try await downloads.fetch(id: kept.id) == kept)
        #expect(try await downloads.fetchSegments(for: kept.id).first?.downloaded == 3)
        #expect(try await downloads.fetch(id: added.id) == nil)
        #expect(try await settings.load().general.theme == .dark)
        #expect(try await db.journalMode() == "wal")
        #expect(try await db.foreignKeysEnabled())
        #expect(try await maintenance.appliedMigrations() == DatabaseSchema.migrationIdentifiers)
        #expect(try await maintenance.integrityCheck() == "ok")

        // Live manager keeps working: writes and reads after restore.
        let after = Fixtures.minimalDownload()
        try await downloads.insert(after)
        #expect(try await downloads.fetchAll().count == 2)

        // A fresh connection to the file sees the restored data too.
        let reopened = try DatabaseManager.open(at: dir.file("live.sqlite"))
        #expect(try await GRDBDownloadRepository(database: reopened).fetchAll().count == 2)
    }

    @Test("Backup overwrites an existing file and is a valid standalone database")
    func backupStandalone() async throws {
        let dir = try TempDirectory()
        let db = try DatabaseManager.open(at: dir.file("live.sqlite"))
        let maintenance = DatabaseMaintenanceService(database: db)
        let target = dir.file("copy.sqlite")
        try Data("old".utf8).write(to: target)
        try await maintenance.backup(to: target)
        let copy = try DatabaseQueue(path: target.path)
        let mode = try await copy.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }
        #expect(mode == "delete")
        let tables = Set(try await copy.read { try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") })
        #expect(Set(DatabaseSchema.allTables).isSubset(of: tables))
        await #expect(throws: NexusError.self) { try await maintenance.backup(to: dir.file("live.sqlite")) }
    }

    @Test("Restore rejects invalid candidates and leaves live data untouched")
    func restoreRejectsInvalid() async throws {
        let dir = try TempDirectory()
        let db = try DatabaseManager.open(at: dir.file("live.sqlite"))
        let downloads = GRDBDownloadRepository(database: db)
        let maintenance = DatabaseMaintenanceService(database: db)
        let item = Fixtures.minimalDownload()
        try await downloads.insert(item)

        await #expect(throws: NexusError.self) { try await maintenance.restore(from: dir.file("missing.sqlite")) }

        let garbage = dir.file("garbage.sqlite")
        try Data(repeating: 0x41, count: 4096).write(to: garbage)
        await #expect(throws: NexusError.self) { try await maintenance.restore(from: garbage) }

        let foreign = dir.file("foreign.sqlite")
        do {
            let other = try DatabaseQueue(path: foreign.path)
            try await other.write { try $0.execute(sql: "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)") }
            try other.close()
        }
        await #expect(throws: NexusError.self) { try await maintenance.restore(from: foreign) }

        let newer = dir.file("newer.sqlite")
        try await maintenance.backup(to: newer)
        do {
            let other = try DatabaseQueue(path: newer.path)
            try await other.write { try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('v42_future')") }
            try other.close()
        }
        await #expect(throws: NexusError.self) { try await maintenance.restore(from: newer) }

        #expect(try await downloads.fetchAll().map(\.id) == [item.id])
        #expect(try await maintenance.integrityCheck() == "ok")
    }

    @Test("In-memory databases support backup and restore")
    func inMemoryBackupRestore() async throws {
        let dir = try TempDirectory()
        let db = try DatabaseManager.inMemory()
        let downloads = GRDBDownloadRepository(database: db)
        let maintenance = DatabaseMaintenanceService(database: db)
        let item = Fixtures.minimalDownload()
        try await downloads.insert(item)
        try await maintenance.backup(to: dir.file("mem.sqlite"))
        try await downloads.delete(id: item.id)
        try await maintenance.restore(from: dir.file("mem.sqlite"))
        #expect(try await downloads.fetch(id: item.id) == item)
        #expect(await maintenance.databaseSizeBytes() > 0)
    }

    @Test("Integrity check, vacuum and size including WAL")
    func diagnostics() async throws {
        let dir = try TempDirectory()
        let url = dir.file("live.sqlite")
        let db = try DatabaseManager.open(at: url)
        let maintenance = DatabaseMaintenanceService(database: db)
        let downloads = GRDBDownloadRepository(database: db)
        for _ in 0..<50 { try await downloads.insert(Fixtures.fullDownload()) }
        #expect(try await maintenance.integrityCheck() == "ok")
        let size = await maintenance.databaseSizeBytes()
        let mainFile = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber).int64Value
        let walFile = (try? FileManager.default.attributesOfItem(atPath: url.path + "-wal")[.size] as? NSNumber)?.int64Value ?? 0
        #expect(walFile > 0)
        #expect(size >= mainFile + walFile)
        for item in try await downloads.fetchAll() { try await downloads.delete(id: item.id) }
        try await maintenance.vacuum()
        #expect(try await maintenance.integrityCheck() == "ok")
        #expect(try await downloads.fetchAll().isEmpty)
    }
}
