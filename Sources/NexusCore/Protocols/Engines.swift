import Foundation

/// HTTP/HTTPS/FTP/media download engine (implemented by NexusDownloadEngine.DownloadManager).
public protocol DownloadEngine: Sendable {
    /// Subscribe to engine events.
    func events() -> AsyncStream<DownloadEvent>
    /// Loads persisted downloads, performs crash recovery and starts queue processing.
    func start() async throws
    /// Pauses active transfers, flushes progress to SQLite and stops scheduling.
    func shutdown() async
    /// HEAD/GET probe of a URL (size, ranges, file name, MIME type) without creating a download.
    func probe(url: URL, headers: [HTTPHeader]) async throws -> RemoteResourceInfo
    func add(_ request: NewDownloadRequest) async throws -> DownloadItem
    func addBatch(_ requests: [NewDownloadRequest]) async throws -> [DownloadItem]
    func pause(_ id: UUID) async throws
    func resume(_ id: UUID) async throws
    func cancel(_ id: UUID) async throws
    /// Restart a failed/cancelled download (keeps completed segments when the resource is unchanged).
    func retry(_ id: UUID) async throws
    /// Removes the record. When `deleteFile` is true, also deletes the completed/partial file.
    func remove(_ id: UUID, deleteFile: Bool) async throws
    func pauseAll() async
    func resumeAll() async
    func retryFailed() async
    /// Computes SHA-256 of the completed file, stores it and compares with the expected hash.
    func verify(_ id: UUID) async throws -> String
    func move(_ id: UUID, toDirectory directory: String) async throws
    func rename(_ id: UUID, to newName: String) async throws
    func setPriority(_ id: UUID, priority: DownloadPriority) async throws
    func setQueue(_ id: UUID, queueID: Int64) async throws
    func reorder(queueID: Int64, orderedIDs: [UUID]) async throws
    func setSpeedLimit(_ id: UUID, bytesPerSecond: Int64?) async throws
    /// Global download limit override (used by bandwidth schedules); nil restores the settings value.
    func setGlobalSpeedLimitOverride(_ bytesPerSecond: Int64?) async
    func startQueue(_ queueID: Int64) async throws
    func stopQueue(_ queueID: Int64) async throws
    func allDownloads() async -> [DownloadItem]
    func download(_ id: UUID) async -> DownloadItem?
    func snapshot(_ id: UUID) async -> DownloadProgressSnapshot?
    /// Currently active download count.
    func activeCount() async -> Int
    /// Re-reads queues after one was created, edited or deleted, and starts downloads the new
    /// limits allow (B24).
    func queuesChanged() async throws

}

/// BitTorrent engine (implemented by NexusTorrent.TorrentManager on top of libtorrent).
public protocol TorrentEngine: Sendable {
    func events() -> AsyncStream<TorrentEvent>
    /// Starts the libtorrent session and restores persisted torrents from resume data.
    func start() async throws
    /// Saves resume data for all torrents and stops the session.
    func shutdown() async
    /// Parses .torrent bytes for preview (no session side effects).
    func inspectTorrent(_ data: Data) throws -> TorrentMetadataInfo
    func parseMagnet(_ uri: String) throws -> MagnetLink
    /// Adds a torrent. Throws ``NexusError/duplicate(_:)`` when the info-hash already exists.
    func add(_ request: AddTorrentRequest) async throws -> TorrentItem
    func allTorrents() async -> [TorrentItem]
    func torrent(_ id: UUID) async -> TorrentItem?
    func pause(_ id: UUID) async throws
    func resume(_ id: UUID) async throws
    /// Stop: pause and exclude from automatic queue management until resumed.
    func stop(_ id: UUID) async throws
    func remove(_ id: UUID, deleteFiles: Bool) async throws
    func recheck(_ id: UUID) async throws
    func reannounce(_ id: UUID) async throws
    func setFilePriorities(_ id: UUID, priorities: [Int: TorrentFilePriority]) async throws
    func setSequential(_ id: UUID, enabled: Bool) async throws
    /// Bytes/second, 0 = unlimited.
    func setLimits(_ id: UUID, download: Int64, upload: Int64, maxConnections: Int) async throws
    func setSeedingPolicy(_ id: UUID, policy: SeedingPolicy) async throws
    func setPriority(_ id: UUID, download: TorrentPriority, upload: TorrentPriority) async throws
    func addTrackers(_ id: UUID, urls: [String]) async throws
    func files(_ id: UUID) async throws -> [TorrentFileEntry]
    func peers(_ id: UUID) async throws -> [TorrentPeerInfo]
    func trackers(_ id: UUID) async throws -> [TorrentTrackerInfo]
    func pieces(_ id: UUID) async throws -> TorrentPieceMap
    func metadata(_ id: UUID) async -> TorrentMetadataInfo?
    func pauseAll() async
    func resumeAll() async
    /// Applies changed torrent settings (limits, DHT/PEX/LSD, ports, encryption, queue limits).
    func apply(settings: TorrentSettings) async
    /// Global download limit override used by bandwidth schedules (nil = settings value).
    func setGlobalDownloadLimitOverride(_ bytesPerSecond: Int64?) async
    func sessionStats() async -> TorrentSessionStats
}

/// Time-based queue scheduler (start/stop windows, bandwidth schedules, post-completion actions).
public protocol DownloadScheduling: Sendable {
    func start() async
    func stop() async
    /// Re-reads schedules from the repository and re-arms timers.
    func reload() async
    /// Next fire date for a schedule, if enabled.
    func nextFireDate(for schedule: DownloadSchedule, after date: Date) -> Date?
    /// Events for UI (e.g. confirmation request for shutdown).
    func events() -> AsyncStream<SchedulerEvent>
    /// Confirms or cancels a pending post-completion action.
    func respondToPendingAction(id: UUID, confirmed: Bool) async
}

public enum SchedulerEvent: Sendable, Hashable {
    case scheduleStarted(scheduleID: Int64)
    case scheduleStopped(scheduleID: Int64)
    /// A post-completion action needs user confirmation; it runs after `deadline` unless cancelled.
    case confirmationRequired(id: UUID, action: PostCompletionAction, deadline: Date)
    case actionCancelled(id: UUID)
}

extension DownloadEngine {
    public func queuesChanged() async throws {}
}
