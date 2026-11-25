import Foundation
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("GRDBSettingsRepository")
struct SettingsRepositoryTests {
    let db: DatabaseManager
    let repo: GRDBSettingsRepository

    init() throws {
        db = try DatabaseManager.inMemory()
        repo = GRDBSettingsRepository(database: db)
    }

    @Test("Empty table loads defaults")
    func defaults() async throws {
        #expect(try await repo.load() == AppSettings.default)
    }

    @Test("Round-trip of every section, one row per section key")
    func roundTrip() async throws {
        var s = AppSettings()
        s.general.theme = .dark
        s.general.defaultDownloadDirectory = "/tmp/dl"
        s.general.fileConflictPolicy = .overwrite
        s.downloads.connectionsPerDownload = 16
        s.downloads.proxy.kind = .socks5
        s.downloads.proxy.host = "127.0.0.1"
        s.downloads.proxy.port = 1080
        s.torrents.seedRatioLimit = nil
        s.torrents.seedTimeLimitMinutes = nil
        s.torrents.encryption = .forced
        s.browser.excludedDomains = ["example.test"]
        s.privacy.historyRetentionDays = 30
        s.resources.progressPersistInterval = 5
        try await repo.save(s)
        #expect(try await repo.load() == s)
        let keys = try db.rawRead { try String.fetchAll($0, sql: "SELECT key FROM application_settings ORDER BY key") }
        #expect(keys == DatabaseSchema.SettingsKey.all.sorted())
        // Saving again replaces rows instead of adding new ones.
        s.general.theme = .light
        try await repo.save(s)
        #expect(try await repo.load().general.theme == .light)
        #expect(try db.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM application_settings") } == 7)
    }

    @Test("Tolerant decode: missing section, missing members, unknown keys and rows, corrupt section")
    func tolerantDecode() async throws {
        var s = AppSettings()
        s.downloads.maxRetries = 9
        s.privacy.checkForUpdates = true
        try await repo.save(s)
        try await db.writer.write { conn in
            try conn.execute(sql: "DELETE FROM application_settings WHERE key = 'general'")
            try conn.execute(sql: """
                UPDATE application_settings SET value = '{"maxRetries": 3, "futureOption": {"nested": true}}'
                WHERE key = 'downloads'
                """)
            try conn.execute(sql: "UPDATE application_settings SET value = '[1, 2, 3]' WHERE key = 'browser'")
            try conn.execute(sql: """
                INSERT INTO application_settings (key, value, updated_at) VALUES ('experimental', '{"x": 1}', 0)
                """)
        }
        let loaded = try await repo.load()
        #expect(loaded.general == GeneralSettings())
        #expect(loaded.downloads.maxRetries == 3)
        #expect(loaded.downloads.connectionsPerDownload == DownloadSettings().connectionsPerDownload)
        #expect(loaded.browser == BrowserSettings())
        #expect(loaded.privacy.checkForUpdates == true)
        #expect(loaded.torrents == s.torrents)
    }

    @Test("Works with SettingsService")
    func settingsService() async throws {
        let service = SettingsService(repository: repo)
        try await service.update { $0.downloads.connectionsPerDownload = 100 }
        let reloaded = try await GRDBSettingsRepository(database: db).load()
        #expect(reloaded.downloads.connectionsPerDownload == 32)
    }

    @Test("Invalid JSON is rejected by the schema")
    func invalidJSONRejected() async throws {
        #expect(throws: (any Error).self) {
            try db.writer.write { conn in
                try conn.execute(sql: "INSERT INTO application_settings (key, value, updated_at) VALUES ('general', '{oops', 0)")
            }
        }
    }
}
