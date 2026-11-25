import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``SettingsRepository``.
///
/// ``AppSettings`` is stored as one `application_settings` row per top-level section
/// (`general`, `downloads`, `torrents`, `browser`, `privacy`, `resources`, `siteVideo`), each a JSON
/// document. Loading is tolerant: a missing row yields that section's defaults, unknown
/// keys are ignored (rows and JSON members), missing members use defaults (via the
/// tolerant `Decodable` implementations in NexusCore), and a section whose JSON cannot
/// be decoded at all falls back to its defaults instead of failing the whole load.
public final class GRDBSettingsRepository: SettingsRepository {
    private let database: DatabaseManager

    /// - Parameter database: The shared, migrated database.
    public init(database: DatabaseManager) {
        self.database = database
    }

    public func load() async throws -> AppSettings {
        let rows = try await database.read { db -> [String: String] in
            var result: [String: String] = [:]
            for record in try SettingRecord.fetchAll(db) {
                result[record.key] = record.value
            }
            return result
        }
        typealias Key = DatabaseSchema.SettingsKey
        var settings = AppSettings()
        settings.general = Self.section(GeneralSettings.self, Key.general, rows) ?? settings.general
        settings.downloads = Self.section(DownloadSettings.self, Key.downloads, rows) ?? settings.downloads
        settings.torrents = Self.section(TorrentSettings.self, Key.torrents, rows) ?? settings.torrents
        settings.browser = Self.section(BrowserSettings.self, Key.browser, rows) ?? settings.browser
        settings.privacy = Self.section(PrivacySettings.self, Key.privacy, rows) ?? settings.privacy
        settings.resources = Self.section(ResourceSettings.self, Key.resources, rows) ?? settings.resources
        settings.siteVideo = Self.section(SiteVideoSettings.self, Key.siteVideo, rows) ?? settings.siteVideo
        return settings
    }

    /// Writes all sections in one transaction.
    public func save(_ settings: AppSettings) async throws {
        typealias Key = DatabaseSchema.SettingsKey
        let sections: [(String, String)] = [
            (Key.general, try DBValue.json(settings.general)),
            (Key.downloads, try DBValue.json(settings.downloads)),
            (Key.torrents, try DBValue.json(settings.torrents)),
            (Key.browser, try DBValue.json(settings.browser)),
            (Key.privacy, try DBValue.json(settings.privacy)),
            (Key.resources, try DBValue.json(settings.resources)),
            (Key.siteVideo, try DBValue.json(settings.siteVideo)),
        ]
        let now = Date()
        try await database.write { db in
            for (key, value) in sections {
                try SettingRecord(key: key, value: value, updatedAt: now).upsert(db)
            }
        }
    }

    private static func section<T: Decodable>(_ type: T.Type, _ key: String, _ rows: [String: String]) -> T? {
        guard let text = rows[key] else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        } catch {
            NexusLog.database.error("Settings section \(key, privacy: .public) is unreadable; using defaults")
            return nil
        }
    }
}
