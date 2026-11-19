import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``DownloadRepository``.
///
/// Every method runs in a single GRDB transaction; writes are serialized by the
/// shared writer. Deleting a missing download is a no-op.
public final class GRDBDownloadRepository: DownloadRepository {
    private let database: DatabaseManager

    /// - Parameter database: The shared, migrated database.
    public init(database: DatabaseManager) {
        self.database = database
    }

    public func insert(_ item: DownloadItem) async throws {
        try await database.write { db in
            if try DownloadRecord.exists(db, key: item.id.uuidString) {
                throw NexusError.duplicate("download \(item.id.uuidString)")
            }
            try DownloadRecord(item).insert(db)
        }
    }

    public func update(_ item: DownloadItem) async throws {
        try await database.write { db in
            let record = DownloadRecord(item)
            try record.update(db)
        }
    }

    public func fetch(id: UUID) async throws -> DownloadItem? {
        try await database.read { db in
            try DownloadRecord.fetchOne(db, key: id.uuidString)?.item
        }
    }

    public func fetchAll() async throws -> [DownloadItem] {
        try await database.read { db in
            try DownloadRecord.fetchAll(db, sql: "SELECT * FROM downloads ORDER BY created_at, rowid").map(\.item)
        }
    }

    public func fetch(statuses: Set<DownloadStatus>) async throws -> [DownloadItem] {
        guard !statuses.isEmpty else { return [] }
        let raw = statuses.map(\.rawValue).sorted()
        return try await database.read { db in
            let placeholders = databaseQuestionMarks(count: raw.count)
            return try DownloadRecord.fetchAll(
                db,
                sql: "SELECT * FROM downloads WHERE status IN (\(placeholders)) ORDER BY created_at, rowid",
                arguments: StatementArguments(raw)
            ).map(\.item)
        }
    }

    public func findByURL(_ url: URL) async throws -> DownloadItem? {
        let text = url.absoluteString
        return try await database.read { db in
            try DownloadRecord.fetchOne(
                db,
                sql: """
                SELECT * FROM downloads
                WHERE url = ? AND status <> 'cancelled'
                ORDER BY created_at DESC, rowid DESC LIMIT 1
                """,
                arguments: [text])?.item
        }
    }

    public func delete(id: UUID) async throws {
        try await database.write { db in
            _ = try DownloadRecord.deleteOne(db, key: id.uuidString)
        }
    }

    // MARK: Segments

    public func replaceSegments(_ segments: [DownloadSegment], for downloadID: UUID) async throws {
        try Self.validate(segments, for: downloadID)
        try await database.write { db in
            try Self.requireDownload(db, downloadID)
            try db.execute(sql: "DELETE FROM download_segments WHERE download_id = ?", arguments: [downloadID.uuidString])
            for segment in segments {
                try DownloadSegmentRecord(segment).insert(db)
            }
        }
    }

    public func fetchSegments(for downloadID: UUID) async throws -> [DownloadSegment] {
        try await database.read { db in
            try DownloadSegmentRecord.fetchAll(
                db,
                sql: "SELECT * FROM download_segments WHERE download_id = ? ORDER BY segment_index",
                arguments: [downloadID.uuidString]
            ).map(\.segment)
        }
    }

    /// Persists all updates in ONE write transaction. Updates for downloads that no
    /// longer exist (deleted concurrently) are skipped. Segments are upserted, so
    /// segments created by dynamic splitting are inserted.
    public func saveProgress(_ updates: [DownloadProgressUpdate]) async throws {
        guard !updates.isEmpty else { return }
        for update in updates {
            try Self.validate(update.segments, for: update.downloadID)
        }
        let skipped = try await database.write { db -> Int in
            let updateDownload = try db.cachedStatement(sql: "UPDATE downloads SET downloaded_bytes = ? WHERE id = ?")
            let upsertSegment = try db.cachedStatement(sql: """
                INSERT INTO download_segments (download_id, segment_index, start_offset, end_offset, downloaded)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (download_id, segment_index) DO UPDATE SET
                    start_offset = excluded.start_offset,
                    end_offset = excluded.end_offset,
                    downloaded = excluded.downloaded
                """)
            var skipped = 0
            for update in updates {
                let id = update.downloadID.uuidString
                try updateDownload.execute(arguments: [max(0, update.downloadedBytes), id])
                guard db.changesCount > 0 else {
                    skipped += 1
                    continue
                }
                for segment in update.segments {
                    try upsertSegment.execute(arguments: [id, segment.index, segment.start, segment.end, max(0, segment.downloaded)])
                }
            }
            return skipped
        }
        if skipped > 0 {
            NexusLog.database.debug("saveProgress skipped \(skipped) update(s) for deleted downloads")
        }
    }

    // MARK: Headers

    /// Replaces the stored headers. Sensitive headers (Authorization, Cookie, …) are
    /// never written to SQLite and are silently dropped.
    public func replaceHeaders(_ headers: [HTTPHeader], for downloadID: UUID) async throws {
        let safe = headers.filter { !$0.isSensitive }
        if safe.count != headers.count {
            NexusLog.database.info("Dropped \(headers.count - safe.count) sensitive header(s) before persisting")
        }
        try await database.write { db in
            try Self.requireDownload(db, downloadID)
            try db.execute(sql: "DELETE FROM download_headers WHERE download_id = ?", arguments: [downloadID.uuidString])
            for (position, header) in safe.enumerated() {
                try DownloadHeaderRecord(downloadID: downloadID, position: position, header: header).insert(db)
            }
        }
    }

    public func fetchHeaders(for downloadID: UUID) async throws -> [HTTPHeader] {
        try await database.read { db in
            try DownloadHeaderRecord.fetchAll(
                db,
                sql: "SELECT * FROM download_headers WHERE download_id = ? ORDER BY position, id",
                arguments: [downloadID.uuidString]
            ).map(\.header)
        }
    }

    // MARK: Ordering

    /// Rewrites `queue_position` (0, 1, 2, …) for every download in the queue in one
    /// transaction: `orderedIDs` first (IDs not in the queue are ignored), then the
    /// remaining downloads of the queue in their previous relative order.
    public func reorder(queueID: Int64, orderedIDs: [UUID]) async throws {
        try await database.write { db in
            let existing = try String.fetchAll(
                db,
                sql: "SELECT id FROM downloads WHERE queue_id = ? ORDER BY queue_position, created_at, rowid",
                arguments: [queueID])
            let members = Set(existing)
            var seen = Set<String>()
            var order: [String] = []
            for id in orderedIDs.map(\.uuidString) where members.contains(id) && seen.insert(id).inserted {
                order.append(id)
            }
            for id in existing where seen.insert(id).inserted {
                order.append(id)
            }
            let statement = try db.cachedStatement(sql: "UPDATE downloads SET queue_position = ? WHERE id = ?")
            for (position, id) in order.enumerated() {
                try statement.execute(arguments: [position, id])
            }
        }
    }

    // MARK: Helpers

    private static func requireDownload(_ db: Database, _ id: UUID) throws {
        guard try DownloadRecord.exists(db, key: id.uuidString) else {
            throw NexusError.notFound("download \(id.uuidString)")
        }
    }

    private static func validate(_ segments: [DownloadSegment], for downloadID: UUID) throws {
        var indices = Set<Int>()
        for segment in segments {
            guard segment.downloadID == downloadID else {
                throw NexusError.invalidArgument("segment \(segment.index) belongs to another download")
            }
            guard segment.index >= 0, segment.start >= 0, segment.end >= segment.start else {
                throw NexusError.invalidArgument("segment \(segment.index) has an invalid range")
            }
            guard indices.insert(segment.index).inserted else {
                throw NexusError.invalidArgument("duplicate segment index \(segment.index)")
            }
        }
    }
}
