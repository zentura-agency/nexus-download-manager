import Foundation

/// Names and conventions of the Nexus SQLite schema.
///
/// Storage conventions (applied consistently by every repository):
/// - Identifiers of downloads and torrents are `TEXT` holding `UUID.uuidString`.
/// - Timestamps are `REAL` seconds since the Foundation reference date
///   (2001-01-01T00:00:00Z, i.e. `Date.timeIntervalSinceReferenceDate`), which
///   round-trips `Date` values exactly. Use `julianday(2001-01-01) + x / 86400`
///   (or add 978307200 for Unix time) when inspecting the database by hand.
/// - Booleans are `INTEGER` 0/1 guarded by CHECK constraints.
/// - Enumerations are stored by raw value guarded by CHECK constraints.
/// - Structured values (category extensions, seeding policy, settings sections,
///   piece availability) are JSON `TEXT`.
public enum DatabaseSchema {
    /// Number of migrations shipped with this build (schema version).
    public static let currentVersion = 2

    /// Migration identifiers in application order (append-only).
    public static let migrationIdentifiers: [String] = ["v1_initial", "v2_site_kind"]

    /// Identifier of the most recent migration.
    public static var latestMigration: String { migrationIdentifiers.last ?? "" }

    /// Table names.
    public enum Table {
        public static let downloads = "downloads"
        public static let downloadSegments = "download_segments"
        public static let downloadHeaders = "download_headers"
        public static let downloadCategories = "download_categories"
        public static let downloadQueue = "download_queue"
        public static let downloadHistory = "download_history"
        public static let downloadSchedules = "download_schedules"
        public static let torrents = "torrents"
        public static let torrentFiles = "torrent_files"
        public static let torrentPeers = "torrent_peers"
        public static let torrentTrackers = "torrent_trackers"
        public static let torrentPieceStates = "torrent_piece_states"
        public static let torrentResumeData = "torrent_resume_data"
        public static let applicationSettings = "application_settings"
        public static let browserIntegrations = "browser_integrations"
        public static let schemaMigrations = "schema_migrations"
    }

    /// Every application table. A database missing any of them is not a valid Nexus database.
    public static let allTables: [String] = [
        Table.downloads, Table.downloadSegments, Table.downloadHeaders, Table.downloadCategories,
        Table.downloadQueue, Table.downloadHistory, Table.downloadSchedules, Table.torrents,
        Table.torrentFiles, Table.torrentPeers, Table.torrentTrackers, Table.torrentPieceStates,
        Table.torrentResumeData, Table.applicationSettings, Table.browserIntegrations,
        Table.schemaMigrations,
    ]

    /// Index names (created by `v1_initial`; the `downloads` ones are recreated by `v2_site_kind`).
    public enum Index {
        public static let downloadsStatus = "idx_downloads_status"
        public static let downloadsCreatedAt = "idx_downloads_created_at"
        public static let downloadsCategoryID = "idx_downloads_category_id"
        public static let downloadsURL = "idx_downloads_url"
        public static let downloadsQueuePosition = "idx_downloads_queue_position"
        public static let downloadSegmentsDownloadID = "idx_download_segments_download_id"
        public static let downloadHeadersDownloadID = "idx_download_headers_download_id"
        public static let downloadHistoryCreatedAt = "idx_download_history_created_at"
        public static let downloadHistoryDownloadID = "idx_download_history_download_id"
        public static let downloadHistoryTorrentID = "idx_download_history_torrent_id"
        public static let downloadQueueSingleDefault = "idx_download_queue_single_default"
        public static let torrentsInfoHash = "idx_torrents_info_hash"
        public static let torrentsCategoryID = "idx_torrents_category_id"
        public static let torrentFilesTorrentID = "idx_torrent_files_torrent_id"
        public static let torrentTrackersTorrentID = "idx_torrent_trackers_torrent_id"
        public static let torrentPeersTorrentID = "idx_torrent_peers_torrent_id"
    }

    /// Settings section keys stored in `application_settings` (one JSON row each).
    public enum SettingsKey {
        public static let general = "general"
        public static let downloads = "downloads"
        public static let torrents = "torrents"
        public static let browser = "browser"
        public static let privacy = "privacy"
        public static let resources = "resources"
        public static let siteVideo = "siteVideo"
        public static let all: [String] = [general, downloads, torrents, browser, privacy, resources, siteVideo]
    }

    /// Name of the default queue seeded by `v1_initial`.
    public static let defaultQueueName = "Main Queue"
    /// Concurrency of the seeded default queue.
    public static let defaultQueueMaxConcurrent = 4
}
