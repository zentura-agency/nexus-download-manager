import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``CategoryRepository``.
///
/// Built-in categories (seeded with the IDs of ``CategoryClassifier/builtIn``) can be
/// edited (name, symbol, extensions, directory, order) but never deleted, and the
/// built-in flag cannot be changed through `save`.
public final class GRDBCategoryRepository: CategoryRepository {
    private let database: DatabaseManager

    /// - Parameter database: The shared, migrated database.
    public init(database: DatabaseManager) {
        self.database = database
    }

    public func fetchAll() async throws -> [DownloadCategory] {
        try await database.read { db in
            try CategoryRecord.fetchAll(db, sql: "SELECT * FROM download_categories ORDER BY sort_order, id").map(\.category)
        }
    }

    /// Inserts when `id == 0` (a new custom category; the stored copy with its new id is
    /// returned), else updates the existing row (``NexusError/notFound(_:)`` if missing).
    @discardableResult
    public func save(_ category: DownloadCategory) async throws -> DownloadCategory {
        let name = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw NexusError.invalidArgument("category name must not be empty") }
        var normalized = category
        normalized.name = name
        normalized.fileExtensions = category.fileExtensions
            .map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
            .filter { !$0.isEmpty }
        let value = normalized
        return try await database.write { db in
            if try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM download_categories WHERE name = ? AND id <> ?)",
                                 arguments: [value.name, value.id]) ?? false {
                throw NexusError.duplicate("category \(value.name)")
            }
            if value.id == 0 {
                var record = CategoryRecord(value)
                record.category.isBuiltIn = false
                try record.insert(db)
                return record.category
            }
            guard let existing = try CategoryRecord.fetchOne(db, key: value.id) else {
                throw NexusError.notFound("category \(value.id)")
            }
            var record = CategoryRecord(value)
            record.category.isBuiltIn = existing.category.isBuiltIn
            try record.update(db)
            return record.category
        }
    }

    /// Refuses built-in categories (``NexusError/invalidArgument(_:)``). Downloads and
    /// torrents in the deleted category move to "Others". Missing ids are a no-op.
    public func delete(id: Int64) async throws {
        try await database.write { db in
            guard let existing = try CategoryRecord.fetchOne(db, key: id) else { return }
            guard !existing.category.isBuiltIn else {
                throw NexusError.invalidArgument("built-in category “\(existing.category.name)” cannot be deleted")
            }
            let others = CategoryClassifier.othersID
            try db.execute(sql: "UPDATE downloads SET category_id = ? WHERE category_id = ?", arguments: [others, id])
            try db.execute(sql: "UPDATE torrents SET category_id = ? WHERE category_id = ?", arguments: [others, id])
            _ = try CategoryRecord.deleteOne(db, key: id)
        }
    }
}
