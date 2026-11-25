import Foundation
import GRDB
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("v2_site_kind migration and site video settings")
struct SiteKindMigrationTests {
    /// Creates a database exactly as a v1-only build left it, with rows in every downloads-related table.
    func makeV1Database(at path: URL) throws -> (download: String, hls: String) {
        let queue = try DatabaseQueue(path: path.path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration(V1InitialSchema.identifier) { db in
            try V1InitialSchema.migrate(db)
            try db.execute(sql: "INSERT INTO schema_migrations (identifier, applied_at) VALUES (?, ?)",
                           arguments: [V1InitialSchema.identifier, 0.0])
        }
        try migrator.migrate(queue)
        let first = UUID().uuidString
        let second = UUID().uuidString
        try queue.write { db in
            for (id, kind, status) in [(first, "http", "paused"), (second, "hls", "completed")] {
                try db.execute(sql: """
                    INSERT INTO downloads (id, kind, source, url, file_name, destination_directory, queue_id, queue_position,
                        status, total_bytes, downloaded_bytes, media_variant_json, has_cookies, created_at, updated_at)
                    VALUES (?, ?, 'browser', ?, 'file.bin', '/tmp', 1, 3, ?, 1000, 500, '{"height":720}', 1, 10, 20)
                    """, arguments: [id, kind, "https://example.test/\(id)", status])
            }
            try db.execute(sql: """
                INSERT INTO download_segments (download_id, segment_index, start_offset, end_offset, downloaded)
                VALUES (?, 0, 0, 999, 500)
                """, arguments: [first])
            try db.execute(sql: "INSERT INTO download_headers (download_id, position, name, value) VALUES (?, 0, 'Accept', '*/*')",
                           arguments: [first])
            try db.execute(sql: "INSERT INTO download_history (download_id, kind, title, created_at) VALUES (?, 'added', 't', 1)",
                           arguments: [first])
        }
        return (first, second)
    }

    @Test("Existing rows, segments and headers survive; 'site' is accepted; invalid kinds are still rejected")
    func migratesV1Database() async throws {
        let dir = try TempDirectory()
        let path = dir.file("nexus.sqlite")
        let ids = try makeV1Database(at: path)

        let db = try DatabaseManager.open(at: path)
        let applied = try db.rawRead { try String.fetchAll($0, sql: "SELECT identifier FROM schema_migrations ORDER BY rowid") }
        #expect(applied == ["v1_initial", "v2_site_kind"])
        #expect(try db.rawRead { try String.fetchAll($0, sql: "SELECT identifier FROM grdb_migrations") } == DatabaseSchema.migrationIdentifiers)

        let repo = GRDBDownloadRepository(database: db)
        let all = try await repo.fetchAll()
        #expect(all.count == 2)
        let first = try #require(all.first { $0.id.uuidString == ids.download })
        #expect(first.kind == .http && first.status == .paused && first.downloadedBytes == 500 && first.totalBytes == 1000)
        #expect(first.hasCookies && first.queuePosition == 3 && first.mediaVariantJSON == "{\"height\":720}")
        #expect(all.contains { $0.id.uuidString == ids.hls && $0.kind == .hls && $0.status == .completed })
        let firstID = try #require(UUID(uuidString: ids.download))
        #expect(try await repo.fetchSegments(for: firstID).count == 1)
        #expect(try await repo.fetchHeaders(for: firstID) == [HTTPHeader(name: "Accept", value: "*/*")])

        // The new kind is accepted, an unknown one is still refused.
        var site = Fixtures.minimalDownload()
        site.kind = .site
        try await repo.insert(site)
        #expect(try await repo.fetch(id: site.id)?.kind == .site)
        #expect(throws: (any Error).self) {
            try db.writer.write { try $0.execute(sql: "UPDATE downloads SET kind = 'torrent' WHERE id = ?", arguments: [site.id.uuidString]) }
        }

        // Indexes are back with their names; foreign keys still cascade and still reject orphans.
        let indexes = Set(try db.rawRead { try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'downloads'") })
        for name in [DatabaseSchema.Index.downloadsStatus, DatabaseSchema.Index.downloadsCreatedAt,
                     DatabaseSchema.Index.downloadsCategoryID, DatabaseSchema.Index.downloadsURL,
                     DatabaseSchema.Index.downloadsQueuePosition] {
            #expect(indexes.contains(name), "missing \(name)")
        }
        #expect(try db.rawRead { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check") }.isEmpty)
        #expect(try await db.foreignKeysEnabled())
        try await repo.delete(id: firstID)
        #expect(try db.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM download_segments") } == 0)
        #expect(try db.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM download_headers") } == 0)
        #expect(try db.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM download_history") } == 1)
        #expect(throws: (any Error).self) {
            try db.writer.write { conn in
                try conn.execute(sql: """
                    INSERT INTO download_segments (download_id, segment_index, start_offset, end_offset, downloaded)
                    VALUES ('00000000-0000-0000-0000-000000000000', 0, 0, 10, 0)
                    """)
            }
        }
        // No leftover temporary table.
        #expect(try db.rawRead { try Bool.fetchOne($0, sql: "SELECT COUNT(*) > 0 FROM sqlite_master WHERE name = 'downloads_v2'") } == false)
    }

    @Test("Reopening a migrated database does not run v2 again")
    func idempotent() throws {
        let dir = try TempDirectory()
        let path = dir.file("nexus.sqlite")
        _ = try makeV1Database(at: path)
        _ = try DatabaseManager.open(at: path)
        let again = try DatabaseManager.open(at: path)
        #expect(try again.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM schema_migrations") } == 2)
        #expect(try again.rawRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM downloads") } == 2)
    }

    @Test("siteVideo settings round-trip as their own row and tolerate bad values")
    func settingsRoundTrip() async throws {
        let db = try DatabaseManager.inMemory()
        let repo = GRDBSettingsRepository(database: db)
        var s = AppSettings()
        s.siteVideo.enabled = true
        s.siteVideo.channel = .nightly
        s.siteVideo.jsRuntime = .systemNode(path: "/opt/homebrew/bin/node")
        s.siteVideo.ffmpegSource = .homebrew
        s.siteVideo.defaultMode = .audio
        s.siteVideo.defaultAudioFormat = .mp3
        s.siteVideo.cookiesMode = .always
        s.siteVideo.cookieSites = [.instagram, .x]
        s.siteVideo.noticeAcknowledged = true
        s.siteVideo.lastUpdateCheck = Date(timeIntervalSinceReferenceDate: 12345)
        try await repo.save(s)
        #expect(try await repo.load() == s)
        let row = try db.rawRead { try String.fetchOne($0, sql: "SELECT value FROM application_settings WHERE key = 'siteVideo'") }
        #expect(row?.contains("\"nightly\"") == true)

        try await db.writer.write { conn in
            try conn.execute(sql: #"UPDATE application_settings SET value = '{"channel":"weekly","enabled":true}' WHERE key = 'siteVideo'"#)
        }
        let loaded = try await repo.load()
        #expect(loaded.siteVideo.channel == .stable)
        #expect(loaded.siteVideo.enabled)
        #expect(loaded.general == s.general)
    }
}
