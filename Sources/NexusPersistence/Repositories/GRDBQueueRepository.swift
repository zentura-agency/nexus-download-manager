import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``QueueRepository``.
///
/// Exactly one queue is the default at any time (enforced by a partial unique index).
/// Saving a queue with `isDefault == true` demotes the previous default in the same
/// transaction; the current default cannot be demoted directly.
public final class GRDBQueueRepository: QueueRepository {
    private let database: DatabaseManager

    /// - Parameter database: The shared, migrated database.
    public init(database: DatabaseManager) {
        self.database = database
    }

    public func fetchAll() async throws -> [DownloadQueueInfo] {
        try await database.read { db in
            try QueueRecord.fetchAll(db, sql: "SELECT * FROM download_queue ORDER BY sort_order, id").map(\.queue)
        }
    }

    public func fetchDefault() async throws -> DownloadQueueInfo {
        try await database.read { db in try Self.defaultQueue(db) }
    }

    /// Inserts when `id == 0` (returns the stored queue with its new id), else updates.
    @discardableResult
    public func save(_ queue: DownloadQueueInfo) async throws -> DownloadQueueInfo {
        let name = queue.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw NexusError.invalidArgument("queue name must not be empty") }
        guard queue.maxConcurrent >= 1 else { throw NexusError.invalidArgument("maxConcurrent must be at least 1") }
        var value = queue
        value.name = name
        let normalized = value
        return try await database.write { db in
            if try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM download_queue WHERE name = ? AND id <> ?)",
                                 arguments: [normalized.name, normalized.id]) ?? false {
                throw NexusError.duplicate("queue \(normalized.name)")
            }
            if normalized.id != 0 {
                guard let existing = try QueueRecord.fetchOne(db, key: normalized.id) else {
                    throw NexusError.notFound("queue \(normalized.id)")
                }
                if existing.queue.isDefault && !normalized.isDefault {
                    throw NexusError.invalidArgument("make another queue the default instead of demoting the default queue")
                }
            }
            if normalized.isDefault {
                try db.execute(sql: "UPDATE download_queue SET is_default = 0 WHERE is_default = 1 AND id <> ?",
                               arguments: [normalized.id])
            }
            var record = QueueRecord(normalized)
            if normalized.id == 0 {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record.queue
        }
    }

    /// Refuses the default queue (``NexusError/invalidArgument(_:)``). Downloads of the
    /// deleted queue are appended to the default queue keeping their relative order;
    /// schedules referencing it fall back to the default queue (queue_id = NULL).
    /// Missing ids are a no-op.
    public func delete(id: Int64) async throws {
        try await database.write { db in
            guard let existing = try QueueRecord.fetchOne(db, key: id) else { return }
            guard !existing.queue.isDefault else {
                throw NexusError.invalidArgument("the default queue cannot be deleted")
            }
            let target = try Self.defaultQueue(db)
            let maxTarget = try Int.fetchOne(
                db, sql: "SELECT MAX(queue_position) FROM downloads WHERE queue_id = ?", arguments: [target.id]) ?? -1
            let minSource = try Int.fetchOne(
                db, sql: "SELECT MIN(queue_position) FROM downloads WHERE queue_id = ?", arguments: [id]) ?? 0
            let offset = maxTarget + 1 - minSource
            try db.execute(
                sql: "UPDATE downloads SET queue_id = ?, queue_position = queue_position + ? WHERE queue_id = ?",
                arguments: [target.id, offset, id])
            _ = try QueueRecord.deleteOne(db, key: id)
        }
    }

    private static func defaultQueue(_ db: Database) throws -> DownloadQueueInfo {
        guard let record = try QueueRecord.fetchOne(db, sql: "SELECT * FROM download_queue WHERE is_default = 1 LIMIT 1") else {
            throw NexusError.notFound("default queue")
        }
        return record.queue
    }
}
