import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``DatabaseMaintenance`` (backup, restore, integrity, vacuum).
///
/// - Backup uses the SQLite online backup API from a consistent read snapshot of the
///   live database into a new single-file database (rollback journal), written to a
///   temporary file first and moved into place, permissions 0600.
/// - Restore opens the candidate read-only, verifies it (integrity_check == "ok", all
///   tables of ``DatabaseSchema/allTables`` present, no migrations unknown to this
///   build, same page size), then copies it INTO the live database with the backup API
///   (candidate → live writer) so every open connection stays valid, and re-runs
///   migrations.
public final class DatabaseMaintenanceService: DatabaseMaintenance {
    private let database: DatabaseManager

    /// - Parameter database: The live, migrated database.
    public init(database: DatabaseManager) {
        self.database = database
    }

    // MARK: Backup

    public func backup(to url: URL) async throws {
        let destination = url.standardizedFileURL
        if let live = database.fileURL, live.resolvingSymlinksInPath().path == destination.resolvingSymlinksInPath().path {
            throw NexusError.invalidArgument("cannot back up the database onto itself")
        }
        let fm = FileManager.default
        let directory = destination.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw NexusError.fileSystem("Cannot create backup directory: \(error.localizedDescription)")
        }
        let temp = directory.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).partial")
        defer { Self.removeDatabaseFiles(at: temp) }

        do {
            let target = try DatabaseQueue(path: temp.path)
            try await database.writer.read { source in
                try target.writeWithoutTransaction { targetDb in
                    try source.backup(to: targetDb)
                }
            }
            // Make the backup a self-contained single file.
            try await target.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = DELETE")
            }
            try target.close()
        } catch {
            throw PersistenceErrors.map(error)
        }

        do {
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: destination)
            }
            for suffix in ["-wal", "-shm", "-journal"] {
                try? fm.removeItem(atPath: destination.path + suffix)
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        } catch {
            throw NexusError.fileSystem("Cannot write backup: \(error.localizedDescription)")
        }
        NexusLog.database.info("Database backed up to \(destination.path, privacy: .private)")
    }

    // MARK: Restore

    public func restore(from url: URL) async throws {
        let source = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw NexusError.notFound("backup file \(source.lastPathComponent)")
        }
        if let live = database.fileURL, live.resolvingSymlinksInPath().path == source.resolvingSymlinksInPath().path {
            throw NexusError.invalidArgument("cannot restore the live database onto itself")
        }

        let candidate: DatabaseQueue
        do {
            candidate = try DatabaseQueue(path: source.path, configuration: DatabaseManager.makeConfiguration(readonly: true))
        } catch {
            throw NexusError.invalidArgument("\(source.lastPathComponent) is not a readable database")
        }
        defer { try? candidate.close() }

        let candidatePageSize: Int
        do {
            candidatePageSize = try await candidate.read { db in try Self.validateCandidate(db) }
        } catch let error as NexusError {
            throw error
        } catch {
            throw NexusError.invalidArgument("\(source.lastPathComponent) is not a valid Nexus database")
        }
        let livePageSize = try await database.read { db in try Int.fetchOne(db, sql: "PRAGMA page_size") ?? 0 }
        guard candidatePageSize == livePageSize else {
            throw NexusError.invalidArgument("backup page size \(candidatePageSize) differs from live page size \(livePageSize)")
        }

        try await database.writeWithoutTransaction { live in
            try candidate.read { candidateDb in
                try candidateDb.backup(to: live)
            }
        }
        database.invalidateReaders()
        try await database.migrate()
        NexusLog.database.info("Database restored from \(source.path, privacy: .private)")
    }

    /// Returns the candidate's page size after verifying it is a healthy Nexus database.
    private static func validateCandidate(_ db: Database) throws -> Int {
        let integrity = try String.fetchAll(db, sql: "PRAGMA integrity_check")
        guard integrity == ["ok"] else {
            throw NexusError.invalidArgument("backup failed integrity check: \(integrity.prefix(5).joined(separator: "; "))")
        }
        let tables = Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'"))
        let missing = DatabaseSchema.allTables.filter { !tables.contains($0) }
        guard missing.isEmpty, tables.contains("grdb_migrations") else {
            let names = missing.isEmpty ? "grdb_migrations" : missing.joined(separator: ", ")
            throw NexusError.invalidArgument("not a Nexus database (missing tables: \(names))")
        }
        let applied = Set(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations"))
        let unknown = applied.subtracting(DatabaseSchema.migrationIdentifiers)
        guard unknown.isEmpty else {
            throw NexusError.invalidArgument("backup was created by a newer version of Nexus")
        }
        return try Int.fetchOne(db, sql: "PRAGMA page_size") ?? 0
    }

    // MARK: Diagnostics

    public func integrityCheck() async throws -> String {
        try await database.read { db in
            try String.fetchAll(db, sql: "PRAGMA integrity_check").joined(separator: "\n")
        }
    }

    public func vacuum() async throws {
        try await database.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM")
            if try String.fetchOne(db, sql: "PRAGMA journal_mode")?.lowercased() == "wal" {
                // Passive checkpoint never blocks readers; it only shrinks the WAL when possible.
                try db.execute(sql: "PRAGMA wal_checkpoint(PASSIVE)")
            }
        }
    }

    /// Size of the database file plus its `-wal` and `-shm` files (page bytes for in-memory).
    public func databaseSizeBytes() async -> Int64 {
        guard let url = database.fileURL else {
            let bytes = try? await database.read { db -> Int64 in
                let count = try Int64.fetchOne(db, sql: "PRAGMA page_count") ?? 0
                let size = try Int64.fetchOne(db, sql: "PRAGMA page_size") ?? 0
                return count * size
            }
            return bytes ?? 0
        }
        let fm = FileManager.default
        var total: Int64 = 0
        for path in [url.path, url.path + "-wal", url.path + "-shm"] {
            if let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    /// Identifiers recorded in `schema_migrations`, oldest first.
    public func appliedMigrations() async throws -> [String] {
        try await database.read { db in
            try String.fetchAll(db, sql: "SELECT identifier FROM schema_migrations ORDER BY applied_at, rowid")
        }
    }

    private static func removeDatabaseFiles(at url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm", "-journal"] where fm.fileExists(atPath: url.path + suffix) {
            try? fm.removeItem(atPath: url.path + suffix)
        }
    }
}
