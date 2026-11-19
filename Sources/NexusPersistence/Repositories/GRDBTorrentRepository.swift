import Foundation
import GRDB
import NexusCore

/// SQLite implementation of ``TorrentRepository``.
///
/// Large blobs (.torrent metadata, fast-resume data) live on disk; only their paths
/// and sizes are stored in `torrent_resume_data`. When `blobDirectory` is given
/// (production: `AppPaths.torrentsDirectory`), blob paths outside it are rejected.
public final class GRDBTorrentRepository: TorrentRepository {
    private let database: DatabaseManager
    private let blobDirectory: URL?

    /// - Parameters:
    ///   - database: The shared, migrated database.
    ///   - blobDirectory: Directory that must contain every referenced blob file
    ///     (nil disables the containment check; paths must still be absolute).
    public init(database: DatabaseManager, blobDirectory: URL? = nil) {
        self.database = database
        self.blobDirectory = blobDirectory
    }

    public func insert(_ item: TorrentItem) async throws {
        try Self.validate(item)
        try await database.write { db in
            if try TorrentRecord.exists(db, key: item.id.uuidString) {
                throw NexusError.duplicate("torrent \(item.id.uuidString)")
            }
            if try Self.existsInfoHash(db, item.infoHash, excluding: nil) {
                throw NexusError.duplicate("torrent with info-hash \(item.infoHash)")
            }
            try TorrentRecord(item).insert(db)
        }
    }

    public func update(_ item: TorrentItem) async throws {
        try Self.validate(item)
        try await database.write { db in
            if try Self.existsInfoHash(db, item.infoHash, excluding: item.id) {
                throw NexusError.duplicate("torrent with info-hash \(item.infoHash)")
            }
            try TorrentRecord(item).update(db)
        }
    }

    public func fetch(id: UUID) async throws -> TorrentItem? {
        try await database.read { db in try TorrentRecord.fetchOne(db, key: id.uuidString)?.item }
    }

    /// Case-insensitive lookup by canonical info-hash.
    public func fetch(infoHash: String) async throws -> TorrentItem? {
        try await database.read { db in
            try TorrentRecord.fetchOne(db, sql: "SELECT * FROM torrents WHERE info_hash = ?", arguments: [infoHash])?.item
        }
    }

    public func fetchAll() async throws -> [TorrentItem] {
        try await database.read { db in
            try TorrentRecord.fetchAll(db, sql: "SELECT * FROM torrents ORDER BY queue_position, added_at, rowid").map(\.item)
        }
    }

    public func delete(id: UUID) async throws {
        try await database.write { db in _ = try TorrentRecord.deleteOne(db, key: id.uuidString) }
    }

    // MARK: Files / trackers / peers

    public func replaceFiles(_ files: [TorrentFileEntry], for torrentID: UUID) async throws {
        guard Set(files.map(\.index)).count == files.count else {
            throw NexusError.invalidArgument("duplicate torrent file index")
        }
        try await database.write { db in
            try Self.requireTorrent(db, torrentID)
            try db.execute(sql: "DELETE FROM torrent_files WHERE torrent_id = ?", arguments: [torrentID.uuidString])
            for file in files {
                try TorrentFileRecord(torrentID: torrentID, file: file).insert(db)
            }
        }
    }

    public func fetchFiles(for torrentID: UUID) async throws -> [TorrentFileEntry] {
        try await database.read { db in
            try TorrentFileRecord.fetchAll(
                db, sql: "SELECT * FROM torrent_files WHERE torrent_id = ? ORDER BY file_index",
                arguments: [torrentID.uuidString]
            ).map(\.file)
        }
    }

    public func replaceTrackers(_ trackers: [TorrentTrackerInfo], for torrentID: UUID) async throws {
        try await database.write { db in
            try Self.requireTorrent(db, torrentID)
            try db.execute(sql: "DELETE FROM torrent_trackers WHERE torrent_id = ?", arguments: [torrentID.uuidString])
            for (position, tracker) in trackers.enumerated() {
                try TorrentTrackerRecord(torrentID: torrentID, position: position, tracker: tracker).insert(db)
            }
        }
    }

    public func fetchTrackers(for torrentID: UUID) async throws -> [TorrentTrackerInfo] {
        try await database.read { db in
            try TorrentTrackerRecord.fetchAll(
                db, sql: "SELECT * FROM torrent_trackers WHERE torrent_id = ? ORDER BY position, id",
                arguments: [torrentID.uuidString]
            ).map(\.tracker)
        }
    }

    /// Replaces stored peers; duplicate ip:port entries keep the last occurrence.
    public func replacePeers(_ peers: [StoredPeer], for torrentID: UUID) async throws {
        try await database.write { db in
            try Self.requireTorrent(db, torrentID)
            try db.execute(sql: "DELETE FROM torrent_peers WHERE torrent_id = ?", arguments: [torrentID.uuidString])
            for peer in peers {
                try TorrentPeerRecord(torrentID: torrentID, peer: peer).insert(db, onConflict: .replace)
            }
        }
    }

    public func fetchPeers(for torrentID: UUID) async throws -> [StoredPeer] {
        try await database.read { db in
            try TorrentPeerRecord.fetchAll(
                db, sql: "SELECT * FROM torrent_peers WHERE torrent_id = ? ORDER BY last_seen_at DESC, id",
                arguments: [torrentID.uuidString]
            ).map(\.peer)
        }
    }

    // MARK: Pieces / blobs

    public func savePieceMap(_ map: TorrentPieceMap, for torrentID: UUID) async throws {
        guard map.pieceCount >= 0 else { throw NexusError.invalidArgument("negative piece count") }
        try await database.write { db in
            try Self.requireTorrent(db, torrentID)
            try TorrentPieceStateRecord(torrentID: torrentID, map: map).upsert(db)
        }
    }

    public func fetchPieceMap(for torrentID: UUID) async throws -> TorrentPieceMap? {
        try await database.read { db in try TorrentPieceStateRecord.fetchOne(db, key: torrentID.uuidString)?.map }
    }

    public func saveBlobReference(_ ref: TorrentBlobReference) async throws {
        try validateBlobPath(ref.metadataPath)
        try validateBlobPath(ref.resumeDataPath)
        guard ref.resumeDataSize >= 0 else { throw NexusError.invalidArgument("negative resume data size") }
        try await database.write { db in
            try Self.requireTorrent(db, ref.torrentID)
            try TorrentResumeDataRecord(ref).upsert(db)
        }
    }

    public func fetchBlobReference(for torrentID: UUID) async throws -> TorrentBlobReference? {
        try await database.read { db in try TorrentResumeDataRecord.fetchOne(db, key: torrentID.uuidString)?.reference }
    }

    // MARK: Stats

    /// Writes the frequently changing columns of every item in ONE transaction.
    /// Items whose torrent no longer exists are skipped.
    public func saveStats(_ items: [TorrentItem]) async throws {
        guard !items.isEmpty else { return }
        for item in items {
            guard item.progress.isFinite else { throw NexusError.invalidArgument("non-finite torrent progress") }
        }
        try await database.write { db in
            let statement = try db.cachedStatement(sql: """
                UPDATE torrents SET
                    state = ?, is_paused = ?, has_metadata = ?, progress = ?,
                    total_wanted = ?, total_wanted_done = ?, total_size = ?,
                    downloaded_bytes = ?, uploaded_bytes = ?,
                    active_seconds = ?, seeding_seconds = ?, error_message = ?,
                    completed_at = ?, updated_at = ?
                WHERE id = ?
                """)
            for item in items {
                try statement.execute(arguments: [
                    item.state.rawValue, item.isPaused, item.hasMetadata, item.progress,
                    item.totalWanted, item.totalWantedDone, item.totalSize,
                    item.downloadedBytes, item.uploadedBytes,
                    item.activeSeconds, item.seedingSeconds, item.errorMessage,
                    DBValue.optionalDate(item.completedAt), DBValue.date(item.updatedAt),
                    item.id.uuidString,
                ])
            }
        }
    }

    // MARK: Helpers

    private func validateBlobPath(_ path: String?) throws {
        guard let path else { return }
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw NexusError.invalidArgument("blob path must be absolute")
        }
        if let blobDirectory {
            try PathSafety.ensure(URL(fileURLWithPath: path), isWithin: blobDirectory)
        }
    }

    private static func validate(_ item: TorrentItem) throws {
        let hash = item.infoHash
        guard !hash.isEmpty, hash.allSatisfy(\.isHexDigit) else {
            throw NexusError.invalidArgument("info-hash must be hexadecimal")
        }
        guard item.progress.isFinite else { throw NexusError.invalidArgument("non-finite torrent progress") }
    }

    private static func existsInfoHash(_ db: Database, _ hash: String, excluding id: UUID?) throws -> Bool {
        if let id {
            return try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM torrents WHERE info_hash = ? AND id <> ?)",
                arguments: [hash, id.uuidString]) ?? false
        }
        return try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM torrents WHERE info_hash = ?)",
                                 arguments: [hash]) ?? false
    }

    private static func requireTorrent(_ db: Database, _ id: UUID) throws {
        guard try TorrentRecord.exists(db, key: id.uuidString) else {
            throw NexusError.notFound("torrent \(id.uuidString)")
        }
    }
}
