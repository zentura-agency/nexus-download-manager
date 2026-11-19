import Foundation

// Persistence contracts. Implemented by NexusPersistence (GRDB/SQLite).
// All methods are safe to call from any task; implementations serialize writes.

public protocol DownloadRepository: Sendable {
    func insert(_ item: DownloadItem) async throws
    func update(_ item: DownloadItem) async throws
    func fetch(id: UUID) async throws -> DownloadItem?
    func fetchAll() async throws -> [DownloadItem]
    func fetch(statuses: Set<DownloadStatus>) async throws -> [DownloadItem]
    /// Most recent non-cancelled download with the same URL (duplicate detection).
    func findByURL(_ url: URL) async throws -> DownloadItem?
    /// Deletes the download and (via ON DELETE CASCADE) its segments and headers.
    func delete(id: UUID) async throws
    func replaceSegments(_ segments: [DownloadSegment], for downloadID: UUID) async throws
    func fetchSegments(for downloadID: UUID) async throws -> [DownloadSegment]
    /// Batched progress write in a single transaction (downloaded_bytes + segment rows).
    func saveProgress(_ updates: [DownloadProgressUpdate]) async throws
    func replaceHeaders(_ headers: [HTTPHeader], for downloadID: UUID) async throws
    func fetchHeaders(for downloadID: UUID) async throws -> [HTTPHeader]
    /// Updates queue_position for the given ordered IDs within a queue.
    func reorder(queueID: Int64, orderedIDs: [UUID]) async throws
}

/// Location of large torrent blobs stored on disk (referenced from SQLite).
public struct TorrentBlobReference: Sendable, Hashable, Codable {
    public var torrentID: UUID
    /// Absolute path to the `.torrent` metadata file (nil until metadata known).
    public var metadataPath: String?
    /// Absolute path to libtorrent fast-resume data (bencoded).
    public var resumeDataPath: String?
    public var resumeDataSize: Int64
    public var updatedAt: Date
    public init(torrentID: UUID, metadataPath: String?, resumeDataPath: String?, resumeDataSize: Int64, updatedAt: Date = Date()) {
        self.torrentID = torrentID
        self.metadataPath = metadataPath
        self.resumeDataPath = resumeDataPath
        self.resumeDataSize = resumeDataSize
        self.updatedAt = updatedAt
    }
}

/// Last-known peer (persisted for statistics and quick reconnect; IPs are local data only).
public struct StoredPeer: Sendable, Hashable, Codable {
    public var ip: String
    public var port: Int
    public var client: String?
    public var lastSeenAt: Date
    public init(ip: String, port: Int, client: String?, lastSeenAt: Date = Date()) {
        self.ip = ip
        self.port = port
        self.client = client
        self.lastSeenAt = lastSeenAt
    }
}

public protocol TorrentRepository: Sendable {
    func insert(_ item: TorrentItem) async throws
    func update(_ item: TorrentItem) async throws
    func fetch(id: UUID) async throws -> TorrentItem?
    func fetch(infoHash: String) async throws -> TorrentItem?
    func fetchAll() async throws -> [TorrentItem]
    /// Deletes torrent row and cascades files/trackers/peers/pieces/resume rows.
    func delete(id: UUID) async throws
    func replaceFiles(_ files: [TorrentFileEntry], for torrentID: UUID) async throws
    func fetchFiles(for torrentID: UUID) async throws -> [TorrentFileEntry]
    func replaceTrackers(_ trackers: [TorrentTrackerInfo], for torrentID: UUID) async throws
    func fetchTrackers(for torrentID: UUID) async throws -> [TorrentTrackerInfo]
    func replacePeers(_ peers: [StoredPeer], for torrentID: UUID) async throws
    func fetchPeers(for torrentID: UUID) async throws -> [StoredPeer]
    func savePieceMap(_ map: TorrentPieceMap, for torrentID: UUID) async throws
    func fetchPieceMap(for torrentID: UUID) async throws -> TorrentPieceMap?
    func saveBlobReference(_ ref: TorrentBlobReference) async throws
    func fetchBlobReference(for torrentID: UUID) async throws -> TorrentBlobReference?
    /// Batched stats update (progress, transferred bytes, state) in one transaction.
    func saveStats(_ items: [TorrentItem]) async throws
}

public protocol CategoryRepository: Sendable {
    func fetchAll() async throws -> [DownloadCategory]
    /// Inserts when id == 0 (returns the new id), else updates.
    @discardableResult func save(_ category: DownloadCategory) async throws -> DownloadCategory
    /// Fails for built-in categories. Downloads in the category move to "Others".
    func delete(id: Int64) async throws
}

public protocol QueueRepository: Sendable {
    func fetchAll() async throws -> [DownloadQueueInfo]
    func fetchDefault() async throws -> DownloadQueueInfo
    @discardableResult func save(_ queue: DownloadQueueInfo) async throws -> DownloadQueueInfo
    /// Fails for the default queue. Downloads move to the default queue.
    func delete(id: Int64) async throws
}

public protocol ScheduleRepository: Sendable {
    func fetchAll() async throws -> [DownloadSchedule]
    @discardableResult func save(_ schedule: DownloadSchedule) async throws -> DownloadSchedule
    func delete(id: Int64) async throws
}

public protocol HistoryRepository: Sendable {
    func append(_ entry: HistoryEntry) async throws
    func fetchRecent(limit: Int) async throws -> [HistoryEntry]
    func fetch(downloadID: UUID) async throws -> [HistoryEntry]
    func fetch(torrentID: UUID) async throws -> [HistoryEntry]
    func purge(olderThan date: Date) async throws
    func clear() async throws
    /// Deletes the given activity entries (downloads and files are not touched).
    func delete(ids: [Int64]) async throws
    /// Aggregate statistics: (completed downloads count, total completed bytes).
    func completionStats() async throws -> (count: Int, bytes: Int64)
    /// Bytes completed per calendar day for the last `days` days (oldest first).
    func dailyCompletedBytes(days: Int) async throws -> [(day: Date, bytes: Int64)]
}

public protocol SettingsRepository: Sendable {
    func load() async throws -> AppSettings
    func save(_ settings: AppSettings) async throws
}

public protocol BrowserIntegrationRepository: Sendable {
    func fetchAll() async throws -> [BrowserIntegrationState]
    func save(_ state: BrowserIntegrationState) async throws
}

/// Database lifecycle operations exposed to Settings.
public protocol DatabaseMaintenance: Sendable {
    /// Online backup (SQLite backup API) to `url`.
    func backup(to url: URL) async throws
    /// Validates `url` as a Nexus database, then replaces the live database contents with it.
    func restore(from url: URL) async throws
    /// Runs `PRAGMA integrity_check`; returns "ok" or diagnostic text.
    func integrityCheck() async throws -> String
    func vacuum() async throws
    func databaseSizeBytes() async -> Int64
    /// Applied migration identifiers, oldest first.
    func appliedMigrations() async throws -> [String]
}
