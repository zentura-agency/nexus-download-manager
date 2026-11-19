import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``HistoryRepository``.
///
/// History rows reference downloads/torrents by id without foreign keys, so the
/// activity log survives deletion of the referenced item.
public final class GRDBHistoryRepository: HistoryRepository {
    private let database: DatabaseManager
    private let calendar: Calendar

    /// - Parameters:
    ///   - database: The shared, migrated database.
    ///   - calendar: Calendar (and time zone) defining "local calendar day" for
    ///     ``dailyCompletedBytes(days:)``. Defaults to the user's current calendar.
    public init(database: DatabaseManager, calendar: Calendar = .current) {
        self.database = database
        self.calendar = calendar
    }

    /// Appends the entry; its `id` is ignored and assigned by SQLite.
    public func append(_ entry: HistoryEntry) async throws {
        var value = entry
        value.id = 0
        let toInsert = value
        try await database.write { db in
            var record = HistoryRecord(toInsert)
            try record.insert(db)
        }
    }

    /// Newest first.
    public func fetchRecent(limit: Int) async throws -> [HistoryEntry] {
        guard limit > 0 else { return [] }
        return try await database.read { db in
            try HistoryRecord.fetchAll(
                db, sql: "SELECT * FROM download_history ORDER BY created_at DESC, id DESC LIMIT ?",
                arguments: [limit]
            ).map(\.entry)
        }
    }

    /// Chronological (oldest first).
    public func fetch(downloadID: UUID) async throws -> [HistoryEntry] {
        try await database.read { db in
            try HistoryRecord.fetchAll(
                db, sql: "SELECT * FROM download_history WHERE download_id = ? ORDER BY created_at, id",
                arguments: [downloadID.uuidString]
            ).map(\.entry)
        }
    }

    /// Chronological (oldest first).
    public func fetch(torrentID: UUID) async throws -> [HistoryEntry] {
        try await database.read { db in
            try HistoryRecord.fetchAll(
                db, sql: "SELECT * FROM download_history WHERE torrent_id = ? ORDER BY created_at, id",
                arguments: [torrentID.uuidString]
            ).map(\.entry)
        }
    }

    /// Deletes entries created strictly before `date`.
    public func purge(olderThan date: Date) async throws {
        try await database.write { db in
            try db.execute(sql: "DELETE FROM download_history WHERE created_at < ?", arguments: [DBValue.date(date)])
        }
    }

    public func clear() async throws {
        try await database.write { db in try db.execute(sql: "DELETE FROM download_history") }
    }

    public func delete(ids: [Int64]) async throws {
        guard !ids.isEmpty else { return }
        try await database.write { db in
            for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min($0 + 500, ids.count)]) }) {
                let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                try db.execute(sql: "DELETE FROM download_history WHERE id IN (\(marks))", arguments: StatementArguments(chunk))
            }
        }
    }

    /// Count of `completed` entries and the sum of their bytes.
    public func completionStats() async throws -> (count: Int, bytes: Int64) {
        let row = try await database.read { db -> CompletionTotals in
            let row = try Row.fetchOne(
                db, sql: "SELECT COUNT(*) AS c, COALESCE(SUM(bytes), 0) AS b FROM download_history WHERE kind = 'completed'")
            return CompletionTotals(count: try row?.value("c") ?? 0, bytes: try row?.value("b") ?? 0)
        }
        return (row.count, row.bytes)
    }

    /// Bytes of `completed` entries per local calendar day, for the last `days` days
    /// including today, oldest first. Days without completions report 0.
    public func dailyCompletedBytes(days: Int) async throws -> [(day: Date, bytes: Int64)] {
        guard days > 0 else { return [] }
        let calendar = self.calendar
        let today = calendar.startOfDay(for: Date())
        var dayStarts: [Date] = []
        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            dayStarts.append(calendar.startOfDay(for: day))
        }
        guard let first = dayStarts.first else { return [] }
        let rows = try await database.read { db -> [CompletedSample] in
            try Row.fetchAll(
                db,
                sql: "SELECT created_at, COALESCE(bytes, 0) AS bytes FROM download_history WHERE kind = 'completed' AND created_at >= ?",
                arguments: [DBValue.date(first)]
            ).map { CompletedSample(date: try $0.date("created_at"), bytes: try $0.value("bytes")) }
        }
        var totals: [Date: Int64] = [:]
        for sample in rows {
            totals[calendar.startOfDay(for: sample.date), default: 0] += sample.bytes
        }
        return dayStarts.map { (day: $0, bytes: totals[$0] ?? 0) }
    }
}

private struct CompletionTotals: Sendable {
    var count: Int
    var bytes: Int64
}

private struct CompletedSample: Sendable {
    var date: Date
    var bytes: Int64
}
