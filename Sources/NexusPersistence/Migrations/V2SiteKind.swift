import Foundation
import GRDB
import NexusCore

/// `v2_site_kind`: allows `downloads.kind = 'site'` (site videos downloaded by the site engine).
///
/// SQLite cannot alter a CHECK constraint, so `downloads` is rebuilt the documented way: create
/// the new table, copy every row, drop the old table, rename, and recreate its indexes. GRDB runs
/// the migration with foreign keys disabled and verifies them afterwards (`foreignKeyChecks:
/// .deferred`), so `download_segments` / `download_headers` rows (ON DELETE CASCADE) are kept.
///
/// IMPORTANT: append-only. The CHECK lists are literal on purpose (see ``V1InitialSchema``).
enum V2SiteKind {
    static let identifier = "v2_site_kind"

    static func migrate(_ db: Database) throws {
        let columns = """
            id, kind, source, url, final_url, referrer, file_name, destination_directory, category_id, queue_id,
            queue_position, priority, status, total_bytes, downloaded_bytes, max_connections, supports_ranges, etag,
            last_modified, mime_type, http_status, error_message, expected_sha256, actual_sha256, speed_limit,
            user_agent, has_credentials, has_cookies, retry_count, media_variant_json, created_at, updated_at,
            started_at, completed_at
            """
        try db.execute(sql: createTable(named: "downloads_v2"))
        try db.execute(sql: "INSERT INTO downloads_v2 (\(columns)) SELECT \(columns) FROM downloads")
        try db.execute(sql: "DROP TABLE downloads")
        try db.execute(sql: "ALTER TABLE downloads_v2 RENAME TO downloads")
        for statement in indexStatements {
            try db.execute(sql: statement)
        }
    }

    static func createTable(named name: String) -> String {
        """
        CREATE TABLE \(name) (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('http', 'ftp', 'hls', 'dash', 'site')),
            source TEXT NOT NULL CHECK (source IN ('manual', 'batch', 'browser', 'media', 'clipboard', 'urlScheme')),
            url TEXT NOT NULL,
            final_url TEXT,
            referrer TEXT,
            file_name TEXT NOT NULL,
            destination_directory TEXT NOT NULL,
            category_id INTEGER REFERENCES download_categories(id) ON DELETE SET NULL,
            queue_id INTEGER REFERENCES download_queue(id) ON DELETE SET NULL,
            queue_position INTEGER NOT NULL DEFAULT 0,
            priority INTEGER NOT NULL DEFAULT 1 CHECK (priority IN (0, 1, 2)),
            status TEXT NOT NULL CHECK (status IN ('created', 'queued', 'connecting', 'downloading', 'pausing',
                'paused', 'resuming', 'verifying', 'completed', 'failed', 'cancelled')),
            total_bytes INTEGER CHECK (total_bytes IS NULL OR total_bytes >= 0),
            downloaded_bytes INTEGER NOT NULL DEFAULT 0 CHECK (downloaded_bytes >= 0),
            max_connections INTEGER NOT NULL DEFAULT 8 CHECK (max_connections >= 1),
            supports_ranges INTEGER CHECK (supports_ranges IS NULL OR supports_ranges IN (0, 1)),
            etag TEXT,
            last_modified TEXT,
            mime_type TEXT,
            http_status INTEGER,
            error_message TEXT,
            expected_sha256 TEXT,
            actual_sha256 TEXT,
            speed_limit INTEGER CHECK (speed_limit IS NULL OR speed_limit >= 0),
            user_agent TEXT,
            has_credentials INTEGER NOT NULL DEFAULT 0 CHECK (has_credentials IN (0, 1)),
            has_cookies INTEGER NOT NULL DEFAULT 0 CHECK (has_cookies IN (0, 1)),
            retry_count INTEGER NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
            media_variant_json TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            started_at REAL,
            completed_at REAL
        )
        """
    }

    /// The `downloads` indexes of `v1_initial` (same names). `downloads` has no triggers or views.
    static let indexStatements: [String] = [
        "CREATE INDEX idx_downloads_status ON downloads(status)",
        "CREATE INDEX idx_downloads_created_at ON downloads(created_at)",
        "CREATE INDEX idx_downloads_category_id ON downloads(category_id)",
        "CREATE INDEX idx_downloads_url ON downloads(url)",
        "CREATE INDEX idx_downloads_queue_position ON downloads(queue_id, queue_position)",
    ]
}
