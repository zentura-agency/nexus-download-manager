import Foundation
import GRDB
import NexusCore

/// `v1_initial`: the complete normalized schema plus seed data.
///
/// IMPORTANT: migrations are append-only. Never edit this SQL once shipped; add a new
/// migration instead. CHECK lists are literal on purpose — they must not follow later
/// changes of the Swift enums (a new enum case requires a table-rebuild migration).
enum V1InitialSchema {
    static let identifier = "v1_initial"

    static func migrate(_ db: Database) throws {
        for statement in schemaStatements {
            try db.execute(sql: statement)
        }
        try seed(db)
    }

    // MARK: - Schema

    static let schemaStatements: [String] = [
        """
        CREATE TABLE schema_migrations (
            identifier TEXT PRIMARY KEY NOT NULL,
            applied_at REAL NOT NULL
        )
        """,
        """
        CREATE TABLE download_categories (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            symbol_name TEXT NOT NULL,
            file_extensions TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(file_extensions)),
            directory TEXT,
            is_built_in INTEGER NOT NULL DEFAULT 0 CHECK (is_built_in IN (0, 1)),
            sort_order INTEGER NOT NULL DEFAULT 0
        )
        """,
        """
        CREATE TABLE download_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            max_concurrent INTEGER NOT NULL DEFAULT 4 CHECK (max_concurrent >= 1),
            is_default INTEGER NOT NULL DEFAULT 0 CHECK (is_default IN (0, 1)),
            is_running INTEGER NOT NULL DEFAULT 1 CHECK (is_running IN (0, 1)),
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        )
        """,
        // At most one default queue.
        "CREATE UNIQUE INDEX idx_download_queue_single_default ON download_queue(is_default) WHERE is_default = 1",
        """
        CREATE TABLE downloads (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('http', 'ftp', 'hls', 'dash')),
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
        """,
        "CREATE INDEX idx_downloads_status ON downloads(status)",
        "CREATE INDEX idx_downloads_created_at ON downloads(created_at)",
        "CREATE INDEX idx_downloads_category_id ON downloads(category_id)",
        "CREATE INDEX idx_downloads_url ON downloads(url)",
        "CREATE INDEX idx_downloads_queue_position ON downloads(queue_id, queue_position)",
        """
        CREATE TABLE download_segments (
            id INTEGER PRIMARY KEY,
            download_id TEXT NOT NULL REFERENCES downloads(id) ON DELETE CASCADE,
            segment_index INTEGER NOT NULL CHECK (segment_index >= 0),
            start_offset INTEGER NOT NULL CHECK (start_offset >= 0),
            end_offset INTEGER NOT NULL CHECK (end_offset >= start_offset),
            downloaded INTEGER NOT NULL DEFAULT 0 CHECK (downloaded >= 0)
        )
        """,
        // Leading column download_id serves lookups by download; uniqueness enables upserts.
        "CREATE UNIQUE INDEX idx_download_segments_download_id ON download_segments(download_id, segment_index)",
        """
        CREATE TABLE download_headers (
            id INTEGER PRIMARY KEY,
            download_id TEXT NOT NULL REFERENCES downloads(id) ON DELETE CASCADE,
            position INTEGER NOT NULL,
            name TEXT NOT NULL,
            value TEXT NOT NULL
        )
        """,
        "CREATE INDEX idx_download_headers_download_id ON download_headers(download_id, position)",
        """
        CREATE TABLE download_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            download_id TEXT,
            torrent_id TEXT,
            kind TEXT NOT NULL CHECK (kind IN ('added', 'started', 'paused', 'resumed', 'completed', 'failed',
                'cancelled', 'removed', 'verified', 'moved', 'extracted')),
            title TEXT NOT NULL,
            detail TEXT,
            bytes INTEGER,
            created_at REAL NOT NULL
        )
        """,
        "CREATE INDEX idx_download_history_created_at ON download_history(created_at)",
        "CREATE INDEX idx_download_history_download_id ON download_history(download_id)",
        "CREATE INDEX idx_download_history_torrent_id ON download_history(torrent_id)",
        """
        CREATE TABLE download_schedules (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            queue_id INTEGER REFERENCES download_queue(id) ON DELETE SET NULL,
            is_enabled INTEGER NOT NULL DEFAULT 1 CHECK (is_enabled IN (0, 1)),
            start_minute INTEGER NOT NULL CHECK (start_minute BETWEEN 0 AND 1439),
            stop_minute INTEGER CHECK (stop_minute IS NULL OR stop_minute BETWEEN 0 AND 1439),
            weekday_mask INTEGER NOT NULL DEFAULT 127 CHECK (weekday_mask BETWEEN 0 AND 127),
            one_shot_date REAL,
            post_completion_action TEXT NOT NULL DEFAULT 'none'
                CHECK (post_completion_action IN ('none', 'quitApplication', 'sleep', 'shutdown')),
            bandwidth_limit INTEGER CHECK (bandwidth_limit IS NULL OR bandwidth_limit >= 0),
            last_run_at REAL
        )
        """,
        """
        CREATE TABLE torrents (
            id TEXT PRIMARY KEY NOT NULL,
            info_hash TEXT NOT NULL COLLATE NOCASE,
            info_hash_v1 TEXT,
            info_hash_v2 TEXT,
            name TEXT NOT NULL,
            magnet_uri TEXT,
            save_path TEXT NOT NULL,
            state TEXT NOT NULL CHECK (state IN ('added', 'checkingResumeData', 'checkingFiles',
                'downloadingMetadata', 'downloading', 'finished', 'seeding', 'paused', 'queued', 'error')),
            is_paused INTEGER NOT NULL DEFAULT 0 CHECK (is_paused IN (0, 1)),
            has_metadata INTEGER NOT NULL DEFAULT 0 CHECK (has_metadata IN (0, 1)),
            protocol_version TEXT NOT NULL DEFAULT 'unknown' CHECK (protocol_version IN ('v1', 'v2', 'hybrid', 'unknown')),
            is_private INTEGER NOT NULL DEFAULT 0 CHECK (is_private IN (0, 1)),
            total_wanted INTEGER NOT NULL DEFAULT 0,
            total_size INTEGER NOT NULL DEFAULT 0,
            total_wanted_done INTEGER NOT NULL DEFAULT 0,
            progress REAL NOT NULL DEFAULT 0,
            downloaded_bytes INTEGER NOT NULL DEFAULT 0,
            uploaded_bytes INTEGER NOT NULL DEFAULT 0,
            piece_count INTEGER NOT NULL DEFAULT 0 CHECK (piece_count >= 0),
            piece_length INTEGER NOT NULL DEFAULT 0 CHECK (piece_length >= 0),
            comment TEXT,
            created_by TEXT,
            creation_date REAL,
            is_sequential INTEGER NOT NULL DEFAULT 0 CHECK (is_sequential IN (0, 1)),
            download_limit INTEGER NOT NULL DEFAULT 0 CHECK (download_limit >= 0),
            upload_limit INTEGER NOT NULL DEFAULT 0 CHECK (upload_limit >= 0),
            max_connections INTEGER NOT NULL DEFAULT 0 CHECK (max_connections >= 0),
            download_priority INTEGER NOT NULL DEFAULT 1 CHECK (download_priority IN (0, 1, 2)),
            upload_priority INTEGER NOT NULL DEFAULT 1 CHECK (upload_priority IN (0, 1, 2)),
            seeding_policy TEXT NOT NULL DEFAULT '{"mode":"useGlobal"}' CHECK (json_valid(seeding_policy)),
            category_id INTEGER REFERENCES download_categories(id) ON DELETE SET NULL,
            queue_position INTEGER NOT NULL DEFAULT 0,
            active_seconds INTEGER NOT NULL DEFAULT 0,
            seeding_seconds INTEGER NOT NULL DEFAULT 0,
            error_message TEXT,
            added_at REAL NOT NULL,
            completed_at REAL,
            updated_at REAL NOT NULL
        )
        """,
        "CREATE UNIQUE INDEX idx_torrents_info_hash ON torrents(info_hash)",
        "CREATE INDEX idx_torrents_category_id ON torrents(category_id)",
        """
        CREATE TABLE torrent_files (
            id INTEGER PRIMARY KEY,
            torrent_id TEXT NOT NULL REFERENCES torrents(id) ON DELETE CASCADE,
            file_index INTEGER NOT NULL CHECK (file_index >= 0),
            path TEXT NOT NULL,
            size INTEGER NOT NULL CHECK (size >= 0),
            priority INTEGER NOT NULL DEFAULT 4 CHECK (priority IN (0, 1, 4, 7)),
            downloaded_bytes INTEGER NOT NULL DEFAULT 0 CHECK (downloaded_bytes >= 0),
            is_pad_file INTEGER NOT NULL DEFAULT 0 CHECK (is_pad_file IN (0, 1)),
            is_symlink INTEGER NOT NULL DEFAULT 0 CHECK (is_symlink IN (0, 1))
        )
        """,
        "CREATE UNIQUE INDEX idx_torrent_files_torrent_id ON torrent_files(torrent_id, file_index)",
        """
        CREATE TABLE torrent_peers (
            id INTEGER PRIMARY KEY,
            torrent_id TEXT NOT NULL REFERENCES torrents(id) ON DELETE CASCADE,
            ip TEXT NOT NULL,
            port INTEGER NOT NULL CHECK (port BETWEEN 0 AND 65535),
            client TEXT,
            last_seen_at REAL NOT NULL
        )
        """,
        "CREATE UNIQUE INDEX idx_torrent_peers_torrent_id ON torrent_peers(torrent_id, ip, port)",
        """
        CREATE TABLE torrent_trackers (
            id INTEGER PRIMARY KEY,
            torrent_id TEXT NOT NULL REFERENCES torrents(id) ON DELETE CASCADE,
            position INTEGER NOT NULL,
            url TEXT NOT NULL,
            tier INTEGER NOT NULL CHECK (tier >= 0),
            status TEXT NOT NULL DEFAULT 'notContacted'
                CHECK (status IN ('notContacted', 'updating', 'working', 'error', 'disabled')),
            message TEXT,
            seeds INTEGER,
            peers INTEGER,
            downloaded INTEGER,
            next_announce REAL,
            last_announce REAL
        )
        """,
        "CREATE INDEX idx_torrent_trackers_torrent_id ON torrent_trackers(torrent_id, position)",
        """
        CREATE TABLE torrent_piece_states (
            torrent_id TEXT PRIMARY KEY NOT NULL REFERENCES torrents(id) ON DELETE CASCADE,
            piece_count INTEGER NOT NULL CHECK (piece_count >= 0),
            have BLOB NOT NULL,
            downloading TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(downloading)),
            availability TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(availability)),
            updated_at REAL NOT NULL
        )
        """,
        """
        CREATE TABLE torrent_resume_data (
            torrent_id TEXT PRIMARY KEY NOT NULL REFERENCES torrents(id) ON DELETE CASCADE,
            metadata_path TEXT,
            resume_data_path TEXT,
            resume_data_size INTEGER NOT NULL DEFAULT 0 CHECK (resume_data_size >= 0),
            updated_at REAL NOT NULL
        )
        """,
        """
        CREATE TABLE application_settings (
            key TEXT PRIMARY KEY NOT NULL,
            value TEXT NOT NULL CHECK (json_valid(value)),
            updated_at REAL NOT NULL
        )
        """,
        """
        CREATE TABLE browser_integrations (
            browser TEXT PRIMARY KEY NOT NULL CHECK (browser IN ('chrome', 'firefox', 'safari')),
            is_enabled INTEGER NOT NULL DEFAULT 1 CHECK (is_enabled IN (0, 1)),
            is_host_installed INTEGER NOT NULL DEFAULT 0 CHECK (is_host_installed IN (0, 1)),
            extension_version TEXT,
            last_seen_at REAL,
            updated_at REAL NOT NULL
        )
        """,
    ]

    // MARK: - Seed data

    static func seed(_ db: Database) throws {
        let now = DBValue.date(Date())
        for category in CategoryClassifier.builtIn {
            try db.execute(
                sql: """
                INSERT INTO download_categories (id, name, symbol_name, file_extensions, directory, is_built_in, sort_order)
                VALUES (?, ?, ?, ?, NULL, 1, ?)
                """,
                arguments: [category.id, category.name, category.symbolName,
                            try DBValue.json(category.fileExtensions), category.sortOrder])
        }
        try db.execute(
            sql: """
            INSERT INTO download_queue (name, max_concurrent, is_default, is_running, sort_order, created_at)
            VALUES (?, ?, 1, 1, 0, ?)
            """,
            arguments: [DatabaseSchema.defaultQueueName, DatabaseSchema.defaultQueueMaxConcurrent, now])
        for browser in ["chrome", "firefox", "safari"] {
            try db.execute(
                sql: """
                INSERT INTO browser_integrations (browser, is_enabled, is_host_installed, extension_version, last_seen_at, updated_at)
                VALUES (?, 1, 0, NULL, NULL, ?)
                """,
                arguments: [browser, now])
        }
    }
}
