import Foundation
import NexusCore

/// BitTorrent engine built on libtorrent-rasterbar 2.0 (``TorrentEngine`` implementation).
///
/// Composition root usage:
/// ```swift
/// let torrents = TorrentManager(repository: torrentRepo, settings: settingsService,
///                               paths: paths, history: historyRepo)
/// try await torrents.start()          // session + restore persisted torrents
/// ...
/// await torrents.shutdown()           // saves resume data for every torrent
/// ```
/// Settings changes are pushed with ``apply(settings:)``; bandwidth schedules use
/// ``setGlobalDownloadLimitOverride(_:)``.
///
/// Priority mapping: download priority → queue position (high = top, low = bottom);
/// upload priority → `max_uploads` (low = 2, normal = `maxUploadSlotsPerTorrent`,
/// high = unlimited). Seeding limits (per-torrent ``SeedingPolicy`` or the global
/// ratio/time settings) are enforced here, once per stats tick.
public actor TorrentManager: TorrentEngine {
    // MARK: Dependencies
    let repository: any TorrentRepository
    let settingsService: SettingsService
    let paths: AppPaths
    let history: any HistoryRepository
    let overrides: TorrentSessionOverrides
    let storage: TorrentStorageManager
    let broadcaster = EventBroadcaster<TorrentEvent>()

    // MARK: Runtime state
    var session: TorrentSession?
    var settings = TorrentSettings()
    var proxy = ProxySettings()
    var globalDownloadOverride: Int64?
    var items: [UUID: TorrentItem] = [:]
    var idByHash: [String: UUID] = [:]
    var metadataCache: [UUID: TorrentMetadataInfo] = [:]
    /// Peers added explicitly (connectPeer / magnet `x.pe`), re-dialed when needed.
    var knownPeers: [UUID: Set<String>] = [:]
    /// Torrents the user resumed after their seeding limit was reached (limit no longer enforced).
    var seedLimitOverrides: Set<UUID> = []
    var resume = TorrentResumeManager()
    var announce = TorrentAnnounceManager()
    var pieceManager = PieceManager()
    var cachedSessionStats = TorrentSessionStats()
    var alertTask: Task<Void, Never>?
    var tickTask: Task<Void, Never>?
    var lastStatsPersist = Date()
    var lastResumeSweep = Date()
    var dirtyStats: Set<UUID> = []

    /// - Parameters:
    ///   - repository: torrent persistence (rows, files, trackers, blobs, stats).
    ///   - settings: source of ``TorrentSettings`` / proxy settings at ``start()``.
    ///   - paths: application paths; blobs live in `paths.torrentsDirectory`.
    ///   - history: activity log (added/completed/paused/removed entries).
    ///   - overrides: session overrides (tests: ``TorrentSessionOverrides/loopback(ignoreLimitsOnLocalNetwork:statsInterval:)``).
    public init(repository: any TorrentRepository, settings: SettingsService, paths: AppPaths,
                history: any HistoryRepository, overrides: TorrentSessionOverrides = .init()) {
        self.repository = repository
        self.settingsService = settings
        self.paths = paths
        self.history = history
        self.overrides = overrides
        self.storage = TorrentStorageManager(paths: paths)
    }

    // MARK: - TorrentEngine: stateless

    public nonisolated func events() -> AsyncStream<TorrentEvent> {
        broadcaster.stream(bufferingNewest: 512)
    }

    public nonisolated func inspectTorrent(_ data: Data) throws -> TorrentMetadataInfo {
        try TorrentParser.parse(data)
    }

    public nonisolated func parseMagnet(_ uri: String) throws -> MagnetLink {
        try MagnetLinkParser.parse(uri)
    }

    // MARK: - Lifecycle

    public func start() async throws {
        guard session == nil else { return }
        let current = await settingsService.current
        settings = current.torrents
        proxy = current.downloads.proxy
        try storage.prepare()
        if overrides.listenInterfaces == nil, settings.listenPort == 0 {
            let port = Int.random(in: 49_152...65_000)
            settings.listenPort = port
            do {
                try await settingsService.update { $0.torrents.listenPort = port }
            } catch {
                NexusLog.torrent.error("Could not persist listen port: \(error.localizedDescription, privacy: .private)")
            }
        }
        let state = storage.read(storage.sessionStateURL)
        let config = SessionConfig.make(settings: settings, proxy: proxy, overrides: overrides,
                                        globalDownloadOverride: globalDownloadOverride, state: state)
        let newSession = try TorrentSession(config: config)
        session = newSession
        let alerts = newSession.startAlertPump()
        alertTask = Task { [weak self] in
            for await alert in alerts {
                guard let self else { return }
                await self.handle(alert)
            }
        }
        await restoreTorrents(newSession)
        lastStatsPersist = Date()
        lastResumeSweep = Date()
        startTicker()
        NexusLog.torrent.info("Torrent engine started with \(self.items.count, privacy: .public) torrent(s)")
    }

    public func shutdown() async {
        guard let s = session else { return }
        tickTask?.cancel()
        tickTask = nil
        // Final snapshot of counters, then resume data for every torrent.
        for status in s.allStatuses() { await ingest(status) }
        await persistStats(all: true)
        let hashes = items.values.map(\.infoHash).filter { idByHash[$0] != nil }
        await saveResumeDataAndWait(hashes, session: s)
        do {
            let state = try s.saveState()
            if !state.isEmpty { try storage.write(state, to: storage.sessionStateURL) }
        } catch {
            NexusLog.torrent.error("Could not save session state: \(error.localizedDescription, privacy: .private)")
        }
        session = nil
        await Task.detached(priority: .utility) { s.close() }.value
        alertTask?.cancel()
        alertTask = nil
        items.removeAll()
        idByHash.removeAll()
        metadataCache.removeAll()
        knownPeers.removeAll()
        seedLimitOverrides.removeAll()
        dirtyStats.removeAll()
        resume = TorrentResumeManager()
        announce = TorrentAnnounceManager()
        pieceManager = PieceManager()
        NexusLog.torrent.info("Torrent engine stopped")
    }

    /// Requests resume data for `hashes` and waits until all alerts arrived or the timeout fired.
    func saveResumeDataAndWait(_ hashes: [String], session s: TorrentSession) async {
        for h in hashes { resume.request(h, session: s) }
        guard !resume.pending.isEmpty else { return }
        let timeout = overrides.shutdownResumeTimeout
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            await self?.abandonResumeWait()
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            resume.setDrainWaiter(c)
        }
        timer.cancel()
    }

    func abandonResumeWait() {
        resume.abandonWaiting()
    }

    func startTicker() {
        let interval = overrides.statsInterval
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { return }
                await self.tick()
            }
        }
    }

    // MARK: - Restore

    /// Re-adds every persisted torrent: resume data first, then the stored .torrent file with
    /// the save path, then the magnet link. Completed pieces are never downloaded again
    /// (resume data or a full recheck of existing files) and the paused state is preserved.
    func restoreTorrents(_ s: TorrentSession) async {
        let stored: [TorrentItem]
        do {
            stored = try await repository.fetchAll()
        } catch {
            NexusLog.torrent.error("Cannot load torrents: \(error.localizedDescription, privacy: .private)")
            return
        }
        for var item in stored {
            items[item.id] = item
            idByHash[item.infoHash] = item.id
            do {
                let result = try await restoreOne(item, session: s)
                if result.infoHash != item.infoHash { idByHash[result.infoHash] = item.id }
                try applyTorrentOptions(item, session: s)
                if item.isPaused { try? s.pause(result.infoHash) } else { try? s.resume(result.infoHash) }
                if let meta = s.metadata(result.infoHash) { metadataCache[item.id] = meta }
            } catch {
                NexusLog.torrent.error("Cannot restore torrent: \(error.localizedDescription, privacy: .private)")
                idByHash.removeValue(forKey: item.infoHash)
                item.state = .error
                item.errorMessage = "Could not restore: \(error.localizedDescription)"
                items[item.id] = item
            }
        }
    }

    private func restoreOne(_ item: TorrentItem, session s: TorrentSession) async throws -> BridgeAddResult {
        let blob = try? await repository.fetchBlobReference(for: item.id)
        let resumeURL = try blob?.resumeDataPath.map { URL(fileURLWithPath: $0) } ?? storage.resumeURL(for: item.infoHash)
        let metadataURL = try blob?.metadataPath.map { URL(fileURLWithPath: $0) } ?? storage.metadataURL(for: item.infoHash)
        var options = TorrentSession.AddOptions()
        options.savePath = item.savePath
        options.paused = item.isPaused
        options.autoManaged = !item.isPaused
        options.sequential = item.isSequential

        if let data = storage.read(resumeURL) {
            do {
                return try s.addResumeData(data, options: options)
            } catch NexusError.duplicate(let msg) {
                throw NexusError.duplicate(msg)
            } catch {
                NexusLog.torrent.error("Resume data rejected, falling back: \(error.localizedDescription, privacy: .private)")
            }
        }
        if let data = storage.read(metadataURL), (try? TorrentParser.parse(data)) != nil {
            let files = (try? await repository.fetchFiles(for: item.id)) ?? []
            options.filePriorities = files.sorted { $0.index < $1.index }.map { UInt8($0.priority.rawValue) }
            return try s.addTorrent(data, options: options)
        }
        let uri = item.magnetURI ?? MagnetLinkParser.makeURI(infoHashV1: item.infoHashV1, infoHashV2: item.infoHashV2,
                                                             name: item.name, trackers: [])
        _ = try MagnetLinkParser.parse(uri)
        return try s.addMagnet(uri, options: options)
    }

    /// Applies per-torrent limits, connection caps and upload slots from the item.
    func applyTorrentOptions(_ item: TorrentItem, session s: TorrentSession) throws {
        let ih = item.infoHash
        try TorrentRateLimiter(session: s).apply(infoHash: ih, download: item.downloadLimit, upload: item.uploadLimit)
        try s.setMaxConnections(ih, TorrentPriorityMapper.maxConnections(for: item, settings: settings))
        try s.setMaxUploads(ih, TorrentPriorityMapper.maxUploads(for: item.uploadPriority, settings: settings))
        try s.setSequential(ih, item.isSequential)
    }

    // MARK: - Shared helpers

    func requireSession() throws -> TorrentSession {
        guard let s = session else { throw NexusError.torrent("Torrent engine is not running") }
        return s
    }

    func requireItem(_ id: UUID) throws -> TorrentItem {
        guard let item = items[id] else { throw NexusError.notFound("torrent \(id.uuidString)") }
        return item
    }

    func emit(_ event: TorrentEvent) {
        broadcaster.send(event)
    }

    func recordHistory(_ kind: HistoryEventKind, _ item: TorrentItem, detail: String? = nil, bytes: Int64? = nil) async {
        do {
            try await history.append(HistoryEntry(torrentID: item.id, kind: kind, title: item.name,
                                                  detail: detail, bytes: bytes))
        } catch {
            NexusLog.torrent.error("History write failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Persists the full item row and emits `.updated`.
    func persistAndPublish(_ item: TorrentItem) async {
        var stored = item
        stored.updatedAt = Date()
        items[item.id] = stored
        emit(.updated(stored))
        do {
            try await repository.update(stored)
        } catch {
            NexusLog.torrent.error("Torrent update failed: \(error.localizedDescription, privacy: .private)")
        }
    }
}
