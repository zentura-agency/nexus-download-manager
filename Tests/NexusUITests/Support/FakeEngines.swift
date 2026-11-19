import Foundation
@testable import NexusCore

/// In-memory download engine that records every call.
actor FakeDownloadEngine: DownloadEngine {
    nonisolated let broadcaster = EventBroadcaster<DownloadEvent>()
    private(set) var calls: [String] = []
    private(set) var addedRequests: [NewDownloadRequest] = []
    private(set) var reorders: [(queueID: Int64, ids: [UUID])] = []
    private var items: [DownloadItem]
    var probeResult: RemoteResourceInfo?
    var probeError: NexusError?
    /// Thrown by `add` unless the request allows duplicates.
    var duplicateError: NexusError?
    var failingOperation: String?
    var verifyResult = String(repeating: "ab", count: 32)
    /// URLs whose batch add is rejected (like a real engine whose probe got 404 / no host).
    var batchRejectedPaths: Set<String> = []
    func setBatchRejected(_ paths: Set<String>) { batchRejectedPaths = paths }

    init(items: [DownloadItem] = []) {
        self.items = items
    }

    nonisolated func events() -> AsyncStream<DownloadEvent> { broadcaster.stream() }
    nonisolated func emit(_ event: DownloadEvent) { broadcaster.send(event) }

    func setProbe(_ info: RemoteResourceInfo?, error: NexusError? = nil) {
        probeResult = info
        probeError = error
    }

    func setDuplicateError(_ error: NexusError?) { duplicateError = error }
    func setFailing(_ operation: String?) { failingOperation = operation }

    private func record(_ name: String, _ id: UUID? = nil) throws {
        calls.append(id.map { "\(name):\($0)" } ?? name)
        if failingOperation == name { throw NexusError.network("simulated \(name) failure", retryable: false) }
    }

    func start() async throws { try record("start") }
    func shutdown() async { calls.append("shutdown") }

    func probe(url: URL, headers: [HTTPHeader]) async throws -> RemoteResourceInfo {
        try record("probe")
        if let probeError { throw probeError }
        return probeResult ?? RemoteResourceInfo(finalURL: url, statusCode: 200, contentLength: 1024, acceptsRanges: true,
                                                 etag: nil, lastModified: nil, mimeType: "application/zip",
                                                 suggestedFileName: nil)
    }

    func add(_ request: NewDownloadRequest) async throws -> DownloadItem {
        try record("add")
        if let duplicateError, !request.allowDuplicate { throw duplicateError }
        addedRequests.append(request)
        let item = DownloadItem(kind: request.kind, source: request.source, url: request.url,
                                fileName: request.fileName ?? FilenameSanitizer.fileName(from: request.url) ?? "download",
                                destinationDirectory: request.destinationDirectory ?? "/tmp",
                                categoryID: request.categoryID, queueID: request.queueID, priority: request.priority,
                                status: request.startImmediately ? .queued : .paused,
                                maxConnections: request.maxConnections ?? 8, expectedSHA256: request.expectedSHA256,
                                speedLimit: request.speedLimit, mediaVariantJSON: request.mediaVariantJSON)
        items.append(item)
        return item
    }

    func addBatch(_ requests: [NewDownloadRequest]) async throws -> [DownloadItem] {
        try record("addBatch")
        var result: [DownloadItem] = []
        for r in requests where !batchRejectedPaths.contains(r.url.path) {
            addedRequests.append(r)
            let item = DownloadItem(source: .batch, url: r.url, fileName: FilenameSanitizer.fileName(from: r.url) ?? "download",
                                    destinationDirectory: "/tmp", status: .queued)
            items.append(item)
            result.append(item)
        }
        return result
    }

    func pause(_ id: UUID) async throws { try record("pause", id) }
    func resume(_ id: UUID) async throws { try record("resume", id) }
    func cancel(_ id: UUID) async throws { try record("cancel", id) }
    func retry(_ id: UUID) async throws { try record("retry", id) }
    func remove(_ id: UUID, deleteFile: Bool) async throws {
        try record(deleteFile ? "removeDeleting" : "remove", id)
        items.removeAll { $0.id == id }
    }
    func pauseAll() async { calls.append("pauseAll") }
    func resumeAll() async { calls.append("resumeAll") }
    func retryFailed() async { calls.append("retryFailed") }
    func verify(_ id: UUID) async throws -> String {
        try record("verify", id)
        return verifyResult
    }
    func move(_ id: UUID, toDirectory directory: String) async throws { try record("move", id) }
    func rename(_ id: UUID, to newName: String) async throws { try record("rename:\(newName)", id) }
    func setPriority(_ id: UUID, priority: DownloadPriority) async throws { try record("priority:\(priority.rawValue)", id) }
    func setQueue(_ id: UUID, queueID: Int64) async throws { try record("queue:\(queueID)", id) }
    func reorder(queueID: Int64, orderedIDs: [UUID]) async throws {
        try record("reorder:\(queueID)")
        reorders.append((queueID, orderedIDs))
    }
    func setSpeedLimit(_ id: UUID, bytesPerSecond: Int64?) async throws {
        try record("speedLimit:\(bytesPerSecond.map(String.init) ?? "nil")", id)
    }
    func setGlobalSpeedLimitOverride(_ bytesPerSecond: Int64?) async { calls.append("globalOverride") }
    func startQueue(_ queueID: Int64) async throws { try record("startQueue:\(queueID)") }
    func stopQueue(_ queueID: Int64) async throws { try record("stopQueue:\(queueID)") }
    func allDownloads() async -> [DownloadItem] { items }
    func download(_ id: UUID) async -> DownloadItem? { items.first { $0.id == id } }
    func snapshot(_ id: UUID) async -> DownloadProgressSnapshot? { nil }
    func activeCount() async -> Int { items.filter(\.status.isActive).count }
}

/// In-memory torrent engine that records every call.
actor FakeTorrentEngine: TorrentEngine {
    nonisolated let broadcaster = EventBroadcaster<TorrentEvent>()
    private(set) var calls: [String] = []
    private(set) var addedRequests: [AddTorrentRequest] = []
    private(set) var appliedSettings: [TorrentSettings] = []
    private(set) var filePriorityChanges: [(UUID, [Int: TorrentFilePriority])] = []
    private var items: [TorrentItem]
    var files: [TorrentFileEntry] = []
    var peers: [TorrentPeerInfo] = []
    var trackers: [TorrentTrackerInfo] = []
    var pieceMap = TorrentPieceMap(pieceCount: 16, have: Data([0xFF, 0x0F]), downloading: [4])
    var session = TorrentSessionStats(dhtNodes: 42, connectedPeers: 3, listenPort: 6881, isListening: true)
    nonisolated let inspectResult: TorrentMetadataInfo?

    init(items: [TorrentItem] = [], inspectResult: TorrentMetadataInfo? = nil) {
        self.items = items
        self.inspectResult = inspectResult
    }

    nonisolated func events() -> AsyncStream<TorrentEvent> { broadcaster.stream() }
    nonisolated func emit(_ event: TorrentEvent) { broadcaster.send(event) }

    func setDetails(files: [TorrentFileEntry], peers: [TorrentPeerInfo], trackers: [TorrentTrackerInfo]) {
        self.files = files
        self.peers = peers
        self.trackers = trackers
    }

    private func record(_ name: String, _ id: UUID? = nil) {
        calls.append(id.map { "\(name):\($0)" } ?? name)
    }

    func start() async throws { record("start") }
    func shutdown() async { record("shutdown") }

    nonisolated func inspectTorrent(_ data: Data) throws -> TorrentMetadataInfo {
        guard let inspectResult else { throw NexusError.invalidTorrent("not configured") }
        return inspectResult
    }

    nonisolated func parseMagnet(_ uri: String) throws -> MagnetLink {
        guard uri.lowercased().hasPrefix("magnet:?"),
              let range = uri.range(of: "xt=urn:btih:") else { throw NexusError.invalidMagnet(uri) }
        let hash = String(uri[range.upperBound...].prefix { $0 != "&" }).lowercased()
        guard hash.count == 40 else { throw NexusError.invalidMagnet("bad hash") }
        let dn = uri.range(of: "dn=").map { String(uri[$0.upperBound...].prefix { $0 != "&" }).removingPercentEncoding ?? "" }
        return MagnetLink(infoHashV1: hash, infoHashV2: nil, displayName: dn, trackers: [], webSeeds: [],
                          exactLength: nil, selectOnly: nil, peers: [], uri: uri)
    }

    func add(_ request: AddTorrentRequest) async throws -> TorrentItem {
        record("add")
        addedRequests.append(request)
        let hash: String
        switch request.source {
        case .magnet(let uri): hash = try parseMagnet(uri).infoHashV1 ?? UUID().uuidString
        case .torrentFile: hash = inspectResult?.canonicalInfoHash ?? UUID().uuidString
        }
        if items.contains(where: { $0.infoHash == hash }) { throw NexusError.duplicate(hash) }
        let item = TorrentItem(infoHash: hash, infoHashV1: hash, name: "Added \(hash.prefix(6))",
                               savePath: request.savePath ?? "/tmp", isPaused: request.startPaused,
                               hasMetadata: { if case .torrentFile = request.source { return true } else { return false } }())
        items.append(item)
        return item
    }

    func allTorrents() async -> [TorrentItem] { items }
    func torrent(_ id: UUID) async -> TorrentItem? { items.first { $0.id == id } }
    func pause(_ id: UUID) async throws { record("pause", id) }
    func resume(_ id: UUID) async throws { record("resume", id) }
    func stop(_ id: UUID) async throws { record("stop", id) }
    func remove(_ id: UUID, deleteFiles: Bool) async throws {
        record(deleteFiles ? "removeDeleting" : "remove", id)
        items.removeAll { $0.id == id }
    }
    func recheck(_ id: UUID) async throws { record("recheck", id) }
    func reannounce(_ id: UUID) async throws { record("reannounce", id) }
    func setFilePriorities(_ id: UUID, priorities: [Int: TorrentFilePriority]) async throws {
        record("filePriorities", id)
        filePriorityChanges.append((id, priorities))
    }
    func setSequential(_ id: UUID, enabled: Bool) async throws { record("sequential:\(enabled)", id) }
    func setLimits(_ id: UUID, download: Int64, upload: Int64, maxConnections: Int) async throws {
        record("limits:\(download):\(upload):\(maxConnections)", id)
    }
    func setSeedingPolicy(_ id: UUID, policy: SeedingPolicy) async throws { record("seeding", id) }
    func setPriority(_ id: UUID, download: TorrentPriority, upload: TorrentPriority) async throws {
        record("priority:\(download.rawValue)", id)
    }
    func addTrackers(_ id: UUID, urls: [String]) async throws { record("trackers:\(urls.count)", id) }
    func files(_ id: UUID) async throws -> [TorrentFileEntry] { record("files", id); return files }
    func peers(_ id: UUID) async throws -> [TorrentPeerInfo] { record("peers", id); return peers }
    func trackers(_ id: UUID) async throws -> [TorrentTrackerInfo] { record("trackers", id); return trackers }
    func pieces(_ id: UUID) async throws -> TorrentPieceMap { record("pieces", id); return pieceMap }
    func metadata(_ id: UUID) async -> TorrentMetadataInfo? { inspectResult }
    func pauseAll() async { record("pauseAll") }
    func resumeAll() async { record("resumeAll") }
    func apply(settings: TorrentSettings) async {
        record("apply")
        appliedSettings.append(settings)
    }
    func setGlobalDownloadLimitOverride(_ bytesPerSecond: Int64?) async { record("globalOverride") }
    func sessionStats() async -> TorrentSessionStats { session }
}

/// Scheduler fake.
actor FakeScheduler: DownloadScheduling {
    nonisolated let broadcaster = EventBroadcaster<SchedulerEvent>()
    private(set) var reloadCount = 0
    private(set) var responses: [(UUID, Bool)] = []

    nonisolated func events() -> AsyncStream<SchedulerEvent> { broadcaster.stream() }
    nonisolated func emit(_ event: SchedulerEvent) { broadcaster.send(event) }

    func start() async {}
    func stop() async {}
    func reload() async { reloadCount += 1 }
    nonisolated func nextFireDate(for schedule: DownloadSchedule, after date: Date) -> Date? { nil }
    func respondToPendingAction(id: UUID, confirmed: Bool) async { responses.append((id, confirmed)) }
}
