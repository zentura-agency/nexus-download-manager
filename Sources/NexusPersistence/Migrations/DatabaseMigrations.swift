import Foundation
import GRDB
import NexusCore

/// Versioned, append-only migrations.
///
/// GRDB records applied migrations in `grdb_migrations`; each migration additionally
/// records itself in the product's `schema_migrations` table (identifier, applied_at)
/// inside the same transaction, so both tables always agree.
public enum DatabaseMigrations {
    /// Builds the migrator with every migration of this build, in order.
    public static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        register(&migrator, V1InitialSchema.identifier, V1InitialSchema.migrate)
        register(&migrator, V2SiteKind.identifier, V2SiteKind.migrate)
        // Append future migrations here, e.g. register(&migrator, "v3_…") { db in … }
        return migrator
    }

    private static func register(
        _ migrator: inout DatabaseMigrator,
        _ identifier: String,
        _ body: @escaping @Sendable (Database) throws -> Void
    ) {
        // Deferred foreign key checks: disabled while a migration rebuilds a table, verified at the end.
        migrator.registerMigration(identifier, foreignKeyChecks: .deferred) { db in
            try body(db)
            try db.execute(
                sql: "INSERT OR REPLACE INTO schema_migrations (identifier, applied_at) VALUES (?, ?)",
                arguments: [identifier, DBValue.date(Date())])
            NexusLog.database.info("Applied migration \(identifier, privacy: .public)")
        }
    }

    /// Throws when the database was migrated by a newer build (contains unknown migrations).
    static func ensureNotSuperseded(_ db: Database, migrator: DatabaseMigrator) throws {
        let applied = try migrator.appliedIdentifiers(db)
        let unknown = applied.subtracting(DatabaseSchema.migrationIdentifiers)
        if !unknown.isEmpty {
            throw NexusError.database(
                "The database was created by a newer version of Nexus (unknown migrations: \(unknown.sorted().joined(separator: ", "))).")
        }
    }

    /// Runs pending migrations on `writer` without blocking the calling task's thread.
    static func migrate(_ writer: any DatabaseWriter) async throws {
        let migrator = makeMigrator()
        try await writer.read { db in
            // grdb_migrations may not exist yet on a brand-new database.
            if try db.tableExists("grdb_migrations") {
                try ensureNotSuperseded(db, migrator: migrator)
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            migrator.asyncMigrate(writer) { result in
                switch result {
                case .success: continuation.resume()
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Synchronous variant used while opening a database.
    static func migrateSync(_ writer: any DatabaseWriter) throws {
        let migrator = makeMigrator()
        try writer.read { db in
            if try db.tableExists("grdb_migrations") {
                try ensureNotSuperseded(db, migrator: migrator)
            }
        }
        try migrator.migrate(writer)
    }
}
