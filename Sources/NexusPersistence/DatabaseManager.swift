import Foundation
import GRDB
import NexusCore

/// Owns the application's SQLite connection(s) and runs migrations on open.
///
/// File databases use a GRDB `DatabasePool` (WAL journal, concurrent readers, one
/// serialized writer), `synchronous = NORMAL`, foreign keys ON (verified) and a busy
/// timeout. In-memory databases (tests) use a `DatabaseQueue`. Both are exposed as
/// ``writer`` (`any DatabaseWriter`), which every repository shares.
///
/// Composition root:
/// ```swift
/// let paths = AppPaths.current()
/// try paths.createDirectories()
/// let db = try DatabaseManager.open(at: paths.databaseURL)
/// let downloads = GRDBDownloadRepository(database: db)
/// ```
public final class DatabaseManager: Sendable {
    /// Seconds a connection waits for a lock before failing with SQLITE_BUSY.
    public static let busyTimeout: TimeInterval = 5

    /// The shared writer (a `DatabasePool` for files, a `DatabaseQueue` in memory).
    public let writer: any DatabaseWriter
    /// Database file location, or nil for in-memory databases.
    public let fileURL: URL?

    private init(writer: any DatabaseWriter, fileURL: URL?) {
        self.writer = writer
        self.fileURL = fileURL
    }

    // MARK: - Factories

    /// Opens (creating if needed) the database file at `url` and applies pending migrations.
    ///
    /// The parent directory is created with 0700 permissions and the database file is
    /// restricted to 0600. Throws ``NexusError/database(_:)`` when the file cannot be
    /// opened, is not a database, was created by a newer version, or the connection
    /// configuration (WAL, foreign keys) could not be verified.
    public static func open(at url: URL) throws -> DatabaseManager {
        let fileURL = url.standardizedFileURL
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw NexusError.fileSystem("Cannot create database directory: \(error.localizedDescription)")
        }
        do {
            let pool = try DatabasePool(path: fileURL.path, configuration: makeConfiguration())
            let manager = DatabaseManager(writer: pool, fileURL: fileURL)
            try manager.verifyConnection(expectWAL: true)
            try DatabaseMigrations.migrateSync(pool)
            restrictPermissions(of: fileURL)
            NexusLog.database.info("Opened database at \(fileURL.path, privacy: .private)")
            return manager
        } catch {
            throw PersistenceErrors.map(error)
        }
    }

    /// Opens the production database at `paths.databaseURL`, creating application directories first.
    public static func openDefault(paths: AppPaths = .current()) throws -> DatabaseManager {
        try paths.createDirectories()
        return try open(at: paths.databaseURL)
    }

    /// Creates a private, migrated in-memory database (tests, previews, benchmarks).
    public static func inMemory() throws -> DatabaseManager {
        do {
            let queue = try DatabaseQueue(configuration: makeConfiguration())
            let manager = DatabaseManager(writer: queue, fileURL: nil)
            try manager.verifyConnection(expectWAL: false)
            try DatabaseMigrations.migrateSync(queue)
            return manager
        } catch {
            throw PersistenceErrors.map(error)
        }
    }

    /// Connection configuration shared by every connection.
    static func makeConfiguration(readonly: Bool = false) -> Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.readonly = readonly
        config.busyMode = .timeout(busyTimeout)
        config.label = "NexusDatabase"
        config.prepareDatabase { db in
            if !db.configuration.readonly {
                try db.execute(sql: "PRAGMA synchronous = NORMAL")
            }
        }
        return config
    }

    private func verifyConnection(expectWAL: Bool) throws {
        let (foreignKeys, journalMode) = try writer.read { db -> (Bool, String) in
            let fk = try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") ?? false
            let mode = try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? ""
            return (fk, mode.lowercased())
        }
        guard foreignKeys else { throw NexusError.database("Foreign key enforcement could not be enabled") }
        if expectWAL, journalMode != "wal" {
            throw NexusError.database("WAL journal mode could not be enabled (got \(journalMode))")
        }
    }

    private static func restrictPermissions(of url: URL) {
        let fm = FileManager.default
        for path in [url.path, url.path + "-wal", url.path + "-shm"] where fm.fileExists(atPath: path) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
    }

    // MARK: - Access (errors mapped to NexusError)

    /// Read-only access in a snapshot transaction.
    func read<T: Sendable>(_ block: @Sendable (Database) throws -> T) async throws -> T {
        do { return try await writer.read(block) } catch { throw PersistenceErrors.map(error) }
    }

    /// Serialized write in a single transaction (rolled back if `block` throws).
    func write<T: Sendable>(_ block: @Sendable (Database) throws -> T) async throws -> T {
        do { return try await writer.write(block) } catch { throw PersistenceErrors.map(error) }
    }

    /// Serialized write outside of any implicit transaction (VACUUM, backup, PRAGMAs).
    func writeWithoutTransaction<T: Sendable>(_ block: @Sendable (Database) throws -> T) async throws -> T {
        do { return try await writer.writeWithoutTransaction(block) } catch { throw PersistenceErrors.map(error) }
    }

    /// Applies pending migrations (used after restoring a backup).
    public func migrate() async throws {
        do { try await DatabaseMigrations.migrate(writer) } catch { throw PersistenceErrors.map(error) }
    }

    /// Value of `PRAGMA journal_mode` for the writer connection (e.g. "wal", "memory").
    public func journalMode() async throws -> String {
        try await read { db in try String.fetchOne(db, sql: "PRAGMA journal_mode")?.lowercased() ?? "" }
    }

    /// Whether foreign key enforcement is active on the connection.
    public func foreignKeysEnabled() async throws -> Bool {
        try await read { db in try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") ?? false }
    }

    /// Drops cached reader connections so they reopen against current file contents.
    func invalidateReaders() {
        (writer as? DatabasePool)?.invalidateReadOnlyConnections()
    }
}
