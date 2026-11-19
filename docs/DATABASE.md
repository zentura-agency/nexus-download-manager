# Database

Nexus keeps all of its state in one local SQLite database, accessed through GRDB 7. Nothing is synchronized to a server. This document describes the schema shipped by the `v1_initial` migration and how the app opens, writes, backs up and restores the database.

Source: `Sources/NexusPersistence/` (`DatabaseManager.swift`, `DatabaseSchema.swift`, `Migrations/`, `Repositories/`, `Records/`, `DatabaseMaintenanceService.swift`).

## Location

| Item | Path |
|---|---|
| Data root | `~/Library/Application Support/NexusDownloadManager/` |
| Database | `<root>/database.sqlite` (plus `database.sqlite-wal` and `database.sqlite-shm` while open) |
| Torrent blobs | `<root>/Torrents/` (`<infohash>.torrent`, `<infohash>.resume`, `session.state`) |
| Other directories | `<root>/Backups/`, `<root>/Logs/`, `<root>/IPC/`, `<root>/Temp/` |

`AppPaths.current()` (`Sources/NexusCore/Support/AppPaths.swift`) uses the `NEXUS_DATA_DIR` environment variable as the root when it is set and non-empty (a leading `~` is expanded). Use it for development, tests and the smoke test so your real data is not touched:

```bash
NEXUS_DATA_DIR=/tmp/nexus-dev swift run NexusDownloadManager
```

`AppPaths.createDirectories()` creates the root and every subdirectory with mode `0700`. `DatabaseManager.open(at:)` also sets `0600` on the database file and its `-wal`/`-shm` files after opening.

Nexus doesn't currently write anything to `Backups/` or `Logs/` itself. Backups go wherever the user saves them, and logs go to the unified log (`os.Logger`).

## Connection setup

`DatabaseManager.open(at:)`:

1. Creates the parent directory (`0700`).
2. Opens a GRDB `DatabasePool`: WAL journal, concurrent readers, one serialized writer.
3. Configures every connection: `foreignKeysEnabled = true`, busy timeout of 5 s (`DatabaseManager.busyTimeout`), and `PRAGMA synchronous = NORMAL` on writable connections.
4. Verifies `PRAGMA foreign_keys` is on and `PRAGMA journal_mode` is `wal`. If either check fails it throws `NexusError.database` and doesn't continue.
5. Refuses databases that contain migrations this build doesn't know about (a database created by a newer version).
6. Runs pending migrations synchronously, then restricts file permissions.

Tests, previews and benchmarks use `DatabaseManager.inMemory()`, which is a `DatabaseQueue` with the same configuration but no WAL.

All repositories share the same writer. Every repository method runs in a single transaction. Errors are mapped to `NexusError` by `PersistenceErrors.map`.

## Storage conventions

| Kind | Stored as |
|---|---|
| Download and torrent ids | `TEXT`, `UUID.uuidString` |
| Timestamps | `REAL`, seconds since 2001-01-01T00:00:00Z (`timeIntervalSinceReferenceDate`). Add 978307200 to get Unix time. |
| Booleans | `INTEGER` 0/1 with a `CHECK` |
| Enums | raw value `TEXT`/`INTEGER` with a literal `CHECK` list |
| Structured values | JSON `TEXT` with `CHECK (json_valid(...))` |

The `CHECK` lists are deliberately literal. Adding an enum case in Swift requires a table-rebuild migration. A value that violates a `CHECK` is reported as `NexusError.database` when read, not as a crash.

## Tables

There are 16 application tables (`DatabaseSchema.allTables`) plus GRDB's own `grdb_migrations`.

### `downloads`

One row per HTTP, FTP, HLS or DASH download.

| Column | Type | Constraints / notes |
|---|---|---|
| `id` | TEXT | PK, not null |
| `kind` | TEXT | `http`, `ftp`, `hls`, `dash` |
| `source` | TEXT | `manual`, `batch`, `browser`, `media`, `clipboard`, `urlScheme` |
| `url` | TEXT | not null; user-info (credentials) is stripped before storing |
| `final_url` | TEXT | URL after redirects |
| `referrer` | TEXT | |
| `file_name` | TEXT | not null, sanitized |
| `destination_directory` | TEXT | not null |
| `category_id` | INTEGER | FK → `download_categories(id)` `ON DELETE SET NULL` |
| `queue_id` | INTEGER | FK → `download_queue(id)` `ON DELETE SET NULL` |
| `queue_position` | INTEGER | not null, default 0 |
| `priority` | INTEGER | 0, 1, 2; default 1 |
| `status` | TEXT | `created`, `queued`, `connecting`, `downloading`, `pausing`, `paused`, `resuming`, `verifying`, `completed`, `failed`, `cancelled` |
| `total_bytes` | INTEGER | null (unknown) or ≥ 0 |
| `downloaded_bytes` | INTEGER | ≥ 0, default 0 |
| `max_connections` | INTEGER | ≥ 1, default 8 |
| `supports_ranges` | INTEGER | null (unknown), 0 or 1 |
| `etag`, `last_modified` | TEXT | validators captured when the download started |
| `mime_type` | TEXT | |
| `http_status` | INTEGER | |
| `error_message` | TEXT | |
| `expected_sha256`, `actual_sha256` | TEXT | |
| `speed_limit` | INTEGER | null or ≥ 0 (bytes/s) |
| `user_agent` | TEXT | |
| `has_credentials`, `has_cookies` | INTEGER | 0/1. These only record that a secret exists. The values live in the Keychain. |
| `retry_count` | INTEGER | ≥ 0 |
| `media_variant_json` | TEXT | selected HLS/DASH variant |
| `created_at`, `updated_at` | REAL | not null |
| `started_at`, `completed_at` | REAL | |

Indexes: `idx_downloads_status(status)`, `idx_downloads_created_at(created_at)`, `idx_downloads_category_id(category_id)`, `idx_downloads_url(url)` (used for duplicate detection), `idx_downloads_queue_position(queue_id, queue_position)`.

### `download_segments`

Byte ranges of a segmented HTTP download (FTP downloads store a single segment).

| Column | Type | Constraints |
|---|---|---|
| `id` | INTEGER | PK |
| `download_id` | TEXT | FK → `downloads(id)` `ON DELETE CASCADE` |
| `segment_index` | INTEGER | ≥ 0 |
| `start_offset` | INTEGER | ≥ 0 |
| `end_offset` | INTEGER | ≥ `start_offset` (inclusive) |
| `downloaded` | INTEGER | ≥ 0; counts only bytes already written to the partial file |

Index: `idx_download_segments_download_id` — **unique** on `(download_id, segment_index)`, which enables the upsert in `saveProgress`.

### `download_headers`

Extra request headers of a download, in order.

| Column | Type | Constraints |
|---|---|---|
| `id` | INTEGER | PK |
| `download_id` | TEXT | FK → `downloads(id)` `ON DELETE CASCADE` |
| `position` | INTEGER | not null |
| `name`, `value` | TEXT | not null |

Index: `idx_download_headers_download_id(download_id, position)`.

`GRDBDownloadRepository.replaceHeaders` silently drops sensitive headers (`Authorization`, `Cookie`, `Proxy-Authorization`, `Set-Cookie`) before writing. They never reach SQLite.

### `download_categories`

| Column | Type | Constraints |
|---|---|---|
| `id` | INTEGER | PK AUTOINCREMENT |
| `name` | TEXT | not null, **unique** |
| `symbol_name` | TEXT | SF Symbol name |
| `file_extensions` | TEXT | JSON array, default `'[]'` |
| `directory` | TEXT | optional custom destination |
| `is_built_in` | INTEGER | 0/1, default 0 |
| `sort_order` | INTEGER | default 0 |

Built-in categories can't be deleted. Deleting a custom category moves its downloads and torrents to *Others* (id 6) in the same transaction.

### `download_queue`

| Column | Type | Constraints |
|---|---|---|
| `id` | INTEGER | PK AUTOINCREMENT |
| `name` | TEXT | not null, **unique** |
| `max_concurrent` | INTEGER | ≥ 1, default 4 |
| `is_default` | INTEGER | 0/1 |
| `is_running` | INTEGER | 0/1, default 1 |
| `sort_order` | INTEGER | default 0 |
| `created_at` | REAL | not null |

Index: `idx_download_queue_single_default` — a partial unique index on `is_default WHERE is_default = 1`, so at most one default queue can exist. The default queue can't be deleted. Deleting another queue appends its downloads to the default queue, keeping their relative order. Schedules that pointed at it fall back to the default queue through `ON DELETE SET NULL`.

### `download_history`

Activity log for downloads and torrents.

| Column | Type | Constraints |
|---|---|---|
| `id` | INTEGER | PK AUTOINCREMENT |
| `download_id`, `torrent_id` | TEXT | **no foreign key**, so history survives deleting the item |
| `kind` | TEXT | `added`, `started`, `paused`, `resumed`, `completed`, `failed`, `cancelled`, `removed`, `verified`, `moved`, `extracted` |
| `title` | TEXT | not null |
| `detail` | TEXT | URLs are redacted (query and credentials removed) |
| `bytes` | INTEGER | |
| `created_at` | REAL | not null |

Indexes: `idx_download_history_created_at`, `idx_download_history_download_id`, `idx_download_history_torrent_id`.

Retention: `privacy.historyRetentionDays` (default 0 = keep forever). When it's greater than 0, entries older than the cutoff are purged at launch and when the setting changes.

### `download_schedules`

| Column | Type | Constraints |
|---|---|---|
| `id` | INTEGER | PK AUTOINCREMENT |
| `name` | TEXT | not null (also validated non-blank in Swift) |
| `queue_id` | INTEGER | FK → `download_queue(id)` `ON DELETE SET NULL`; null = default queue |
| `is_enabled` | INTEGER | 0/1, default 1 |
| `start_minute` | INTEGER | 0…1439 (minute of day) |
| `stop_minute` | INTEGER | null or 0…1439 |
| `weekday_mask` | INTEGER | 0…127, default 127; 0 = one-shot (requires `one_shot_date`) |
| `one_shot_date` | REAL | |
| `post_completion_action` | TEXT | `none`, `quitApplication`, `sleep`, `shutdown` |
| `bandwidth_limit` | INTEGER | null or ≥ 0 (bytes/s) |
| `last_run_at` | REAL | |

### `torrents`

| Column | Type | Constraints / notes |
|---|---|---|
| `id` | TEXT | PK |
| `info_hash` | TEXT | not null, `COLLATE NOCASE`; canonical hash (v1 SHA-1 hex if present, else v2 SHA-256 hex) |
| `info_hash_v1`, `info_hash_v2` | TEXT | |
| `name` | TEXT | not null |
| `magnet_uri` | TEXT | |
| `save_path` | TEXT | not null |
| `state` | TEXT | `added`, `checkingResumeData`, `checkingFiles`, `downloadingMetadata`, `downloading`, `finished`, `seeding`, `paused`, `queued`, `error` |
| `is_paused`, `has_metadata`, `is_private`, `is_sequential` | INTEGER | 0/1 |
| `protocol_version` | TEXT | `v1`, `v2`, `hybrid`, `unknown` |
| `total_wanted`, `total_size`, `total_wanted_done` | INTEGER | default 0 |
| `progress` | REAL | default 0 (must be finite) |
| `downloaded_bytes`, `uploaded_bytes` | INTEGER | all-time counters |
| `piece_count`, `piece_length` | INTEGER | ≥ 0 |
| `comment`, `created_by` | TEXT | |
| `creation_date` | REAL | |
| `download_limit`, `upload_limit`, `max_connections` | INTEGER | ≥ 0, 0 = unlimited / default |
| `download_priority`, `upload_priority` | INTEGER | 0, 1, 2 |
| `seeding_policy` | TEXT | JSON, default `{"mode":"useGlobal"}`. Other values: `{"mode":"unlimited"}`, `{"mode":"noSeeding"}`, `{"mode":"custom","ratio":1.5,"minutes":60}` |
| `category_id` | INTEGER | FK → `download_categories(id)` `ON DELETE SET NULL` |
| `queue_position` | INTEGER | |
| `active_seconds`, `seeding_seconds` | INTEGER | |
| `error_message` | TEXT | |
| `added_at`, `updated_at` | REAL | not null |
| `completed_at` | REAL | |

Indexes: `idx_torrents_info_hash` — **unique** on `info_hash` (case-insensitive), `idx_torrents_category_id`. The repository also rejects non-hex info-hashes and duplicate hashes before writing.

### `torrent_files`, `torrent_peers`, `torrent_trackers`

All three have `torrent_id TEXT NOT NULL REFERENCES torrents(id) ON DELETE CASCADE`.

| Table | Columns | Index |
|---|---|---|
| `torrent_files` | `id`, `file_index` (≥ 0), `path`, `size` (≥ 0), `priority` (0, 1, 4, 7; default 4), `downloaded_bytes`, `is_pad_file`, `is_symlink` | unique `(torrent_id, file_index)` |
| `torrent_peers` | `id`, `ip`, `port` (0…65535), `client`, `last_seen_at` | unique `(torrent_id, ip, port)` |
| `torrent_trackers` | `id`, `position`, `url`, `tier` (≥ 0), `status` (`notContacted`, `updating`, `working`, `error`, `disabled`), `message`, `seeds`, `peers`, `downloaded`, `next_announce`, `last_announce` | `(torrent_id, position)` |

### `torrent_piece_states`

One row per torrent (`torrent_id` is the PK and an FK with `ON DELETE CASCADE`).

| Column | Type | Notes |
|---|---|---|
| `piece_count` | INTEGER | ≥ 0 |
| `have` | BLOB | bitfield, MSB first |
| `downloading` | TEXT | JSON array of piece indices |
| `availability` | TEXT | JSON array |
| `updated_at` | REAL | |

### `torrent_resume_data`

One row per torrent (`torrent_id` PK, FK `ON DELETE CASCADE`). It stores only **references** to blobs on disk:

| Column | Type | Notes |
|---|---|---|
| `metadata_path` | TEXT | absolute path of `<infohash>.torrent` |
| `resume_data_path` | TEXT | absolute path of `<infohash>.resume` |
| `resume_data_size` | INTEGER | ≥ 0 |
| `updated_at` | REAL | |

### `application_settings`

| Column | Type | Constraints |
|---|---|---|
| `key` | TEXT | PK |
| `value` | TEXT | `CHECK (json_valid(value))` |
| `updated_at` | REAL | |

### `browser_integrations`

| Column | Type | Constraints |
|---|---|---|
| `browser` | TEXT | PK; `chrome`, `firefox`, `safari` |
| `is_enabled` | INTEGER | 0/1, default 1 |
| `is_host_installed` | INTEGER | 0/1, default 0 |
| `extension_version` | TEXT | |
| `last_seen_at` | REAL | persisted at most once a minute per browser |
| `updated_at` | REAL | |

### `schema_migrations`

| Column | Type |
|---|---|
| `identifier` | TEXT PK |
| `applied_at` | REAL |

## Foreign keys and delete behavior

| Parent deleted | Effect |
|---|---|
| `downloads` row | `download_segments` and `download_headers` rows are deleted (CASCADE). `download_history` rows stay. |
| `torrents` row | `torrent_files`, `torrent_peers`, `torrent_trackers`, `torrent_piece_states` and `torrent_resume_data` rows are deleted (CASCADE). History stays. The blob files are deleted separately by `TorrentManager.remove` (`TorrentStorageManager.removeBlobs`). |
| `download_categories` row | `downloads.category_id` / `torrents.category_id` become NULL (SET NULL). The repository first moves them to *Others*, so in practice they end up in *Others*. |
| `download_queue` row | `downloads.queue_id` and `download_schedules.queue_id` become NULL (SET NULL). The repository first moves downloads to the default queue. |

Foreign key enforcement is on for every connection and is verified when the database is opened.

## Seed data

`v1_initial` inserts:

| Table | Rows |
|---|---|
| `download_categories` | Programs (1), Videos (2), Music (3), Documents (4), Archives (5), Others (6). All have `is_built_in = 1` and extension lists from `CategoryClassifier.builtIn`. |
| `download_queue` | `Main Queue`, `max_concurrent = 4`, default, running |
| `browser_integrations` | `chrome`, `firefox`, `safari`, all enabled, host not installed |

Settings aren't seeded. A missing settings row means "use defaults".

## Migrations

- Migrations are registered in `DatabaseMigrations.makeMigrator()` and are **append-only**. Never edit `V1InitialSchema` after it has shipped. Add a new migration instead and add its identifier to `DatabaseSchema.migrationIdentifiers`.
- GRDB records applied migrations in `grdb_migrations`. Each migration also inserts `(identifier, applied_at)` into `schema_migrations` **inside the same transaction**, so both tables always agree. Settings → Advanced → Database shows the `schema_migrations` list.
- On open and after a restore, a database whose `grdb_migrations` contains identifiers unknown to this build is refused with "created by a newer version of Nexus". Downgrades are not supported.
- Current schema version: 1 (`v1_initial`).

## How settings are stored

`AppSettings` is split into six sections, and each section is one row of `application_settings` holding a JSON document:

| `key` | Swift type |
|---|---|
| `general` | `GeneralSettings` |
| `downloads` | `DownloadSettings` (includes proxy settings, not the proxy password) |
| `torrents` | `TorrentSettings` |
| `browser` | `BrowserSettings` |
| `privacy` | `PrivacySettings` |
| `resources` | `ResourceSettings` |

`GRDBSettingsRepository.save` upserts all six rows in one transaction. Loading is tolerant:

- A missing row gives that section's defaults.
- Missing JSON members get their defaults (custom `Decodable` initializers in `AppSettings.swift`).
- Unknown rows and unknown members are ignored.
- A section that can't be decoded at all falls back to its defaults and logs an error. It doesn't fail the whole load.

Secrets are never stored here. The proxy password, download credentials and cookies live in the Keychain (see [SECURITY.md](SECURITY.md)).

## Torrent blobs

Large binary data stays out of SQLite (ARCHITECTURE ADR-4):

| File in `<root>/Torrents/` | Content | Written |
|---|---|---|
| `<infohash>.torrent` | bencoded metadata | when a .torrent is added, or when magnet metadata arrives and passes `TorrentParser` |
| `<infohash>.resume` | libtorrent fast-resume data | on every `save_resume_data` alert |
| `session.state` | libtorrent session state (DHT routing table) | on engine shutdown |

`TorrentStorageManager` only accepts lowercase hex info-hashes of 40 or 64 characters as file names. It writes each file to a temporary file (`0600`) and renames it into place atomically. The directory is `0700`. `GRDBTorrentRepository` is created with `blobDirectory = AppPaths.torrentsDirectory` and rejects blob paths that aren't absolute or that resolve outside that directory (`PathSafety.ensure`).

A backup of `database.sqlite` does **not** include the `Torrents/` directory. Copy it too if you need torrents to resume without a full recheck.

## Batched progress writes

Progress writes are batched so a high-throughput download doesn't turn into thousands of transactions:

- **HTTP downloads.** Every 250 ms the engine publishes a progress event in memory. Every `resources.progressPersistInterval` seconds (default 2 s, clamped to 0.5–30 s) it calls `GRDBDownloadRepository.saveProgress` with one update per running download. That is **one write transaction** for all of them, using two cached statements: `UPDATE downloads SET downloaded_bytes` and an upsert into `download_segments`, so segments created by dynamic splitting are inserted. Updates for downloads deleted in the meantime are skipped. Segments are also written whenever a transfer stops (pause, error, shutdown, completion).
- **Torrents.** `TorrentRepository.saveStats` updates the frequently changing columns of every changed torrent in one transaction every 10 s (`statsPersistInterval`), and for all torrents at shutdown. Piece maps and peers of downloading torrents are saved every 60 s and on completion.

Only bytes already written to the partial file are counted in `download_segments.downloaded`. See [DOWNLOAD_ENGINE.md](DOWNLOAD_ENGINE.md#crash-and-restart-recovery) for what that does and doesn't guarantee.

Measured with `swift run -c release nexus-bench --mode db` (file database in a temporary directory): 10,000 download inserts, one transaction each, in 2.08 s; one batched `saveProgress` of 10,000 downloads (4 segments each) at about 56,700 downloads/s.

## Backup and restore

The UI is in Settings → Advanced → Database (`DatabaseSection` in `PrivacyAdvancedTabs.swift`). The suggested file name is `Nexus Backup yyyy-MM-dd HHmm.sqlite`.

### Backup (`DatabaseMaintenanceService.backup(to:)`)

1. Refuses a destination that resolves to the live database file.
2. Creates the destination directory (`0700`).
3. Opens a new database at a hidden temporary file next to the destination (`.<name>.<uuid>.partial`).
4. Copies the live database with the SQLite online backup API from a consistent read snapshot, so the app keeps running.
5. Switches the copy to `journal_mode = DELETE`, so the backup is a single self-contained file.
6. Moves it into place (replacing an existing file), removes any stray `-wal`/`-shm`/`-journal` files next to it, and sets `0600`.

The temporary file is always cleaned up.

### Restore (`DatabaseMaintenanceService.restore(from:)`)

The UI asks for confirmation first, because restoring replaces all downloads, torrents, categories, schedules and settings. Safety checks run **before** any live data is touched:

| Check | Failure |
|---|---|
| File exists | `notFound` |
| Not the live database itself | `invalidArgument` |
| Opens read-only as SQLite | "is not a readable database" |
| `PRAGMA integrity_check` returns exactly `ok` | "backup failed integrity check: …" (first 5 messages) |
| Every table in `DatabaseSchema.allTables` and `grdb_migrations` exists | "not a Nexus database (missing tables: …)" |
| No migration identifiers unknown to this build | "backup was created by a newer version of Nexus" |
| Same `page_size` as the live database | "backup page size … differs …" |

If every check passes, the candidate is copied **into** the live database with the backup API (candidate → live writer), so open connections stay valid. Then the reader connections are invalidated, migrations are re-run, and the UI reloads settings and all data. If any check fails, the live database is left unchanged.

Limitations:

- Restore doesn't touch `Torrents/`, the Keychain or files on disk. Restoring an old backup can reference torrents whose blobs or downloaded data no longer exist (they're then re-added from the stored .torrent or magnet, or marked as errors), and downloads whose credentials or cookies were deleted.
- Restore replaces the database under running engines. They aren't restarted; the UI reloads from the services afterwards.

## Integrity check and vacuum

- **Integrity Check** runs `PRAGMA integrity_check` and shows "Integrity check passed" when the result is `ok`, otherwise the messages. The launch smoke test runs it too.
- **Vacuum** runs `VACUUM`, then `PRAGMA wal_checkpoint(PASSIVE)` in WAL mode. The passive checkpoint never blocks readers.
- **Size** is the sum of `database.sqlite`, `-wal` and `-shm`.

## Inspecting by hand

Use a copy, or quit the app first:

```bash
sqlite3 ~/Library/Application\ Support/NexusDownloadManager/database.sqlite \
  "SELECT file_name, status, datetime(created_at + 978307200, 'unixepoch') FROM downloads ORDER BY created_at DESC LIMIT 10;"
```
