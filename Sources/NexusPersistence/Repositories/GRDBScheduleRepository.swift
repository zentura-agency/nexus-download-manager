import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``ScheduleRepository``.
public final class GRDBScheduleRepository: ScheduleRepository {
    private let database: DatabaseManager

    /// - Parameter database: The shared, migrated database.
    public init(database: DatabaseManager) {
        self.database = database
    }

    public func fetchAll() async throws -> [DownloadSchedule] {
        try await database.read { db in
            try ScheduleRecord.fetchAll(db, sql: "SELECT * FROM download_schedules ORDER BY start_minute, id").map(\.schedule)
        }
    }

    /// Inserts when `id == 0` (returns the stored schedule with its new id), else updates
    /// (``NexusError/notFound(_:)`` if missing). Validates minute ranges and weekday mask.
    @discardableResult
    public func save(_ schedule: DownloadSchedule) async throws -> DownloadSchedule {
        try Self.validate(schedule)
        return try await database.write { db in
            if let queueID = schedule.queueID, try !QueueRecord.exists(db, key: queueID) {
                throw NexusError.notFound("queue \(queueID)")
            }
            var record = ScheduleRecord(schedule)
            if schedule.id == 0 {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record.schedule
        }
    }

    /// Deletes the schedule; missing ids are a no-op.
    public func delete(id: Int64) async throws {
        try await database.write { db in _ = try ScheduleRecord.deleteOne(db, key: id) }
    }

    private static func validate(_ s: DownloadSchedule) throws {
        guard !s.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NexusError.invalidArgument("schedule name must not be empty")
        }
        guard (0...1439).contains(s.startMinute) else { throw NexusError.invalidArgument("startMinute out of range") }
        if let stop = s.stopMinute, !(0...1439).contains(stop) {
            throw NexusError.invalidArgument("stopMinute out of range")
        }
        guard (0...0b111_1111).contains(s.weekdayMask) else { throw NexusError.invalidArgument("invalid weekday mask") }
        if s.weekdayMask == 0, s.oneShotDate == nil {
            throw NexusError.invalidArgument("one-shot schedules need a date")
        }
        if let limit = s.bandwidthLimit, limit < 0 { throw NexusError.invalidArgument("negative bandwidth limit") }
    }
}
