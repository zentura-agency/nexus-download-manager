import Foundation
@testable import NexusCore
@testable import NexusUI

/// AppServices wired to in-memory fakes, plus handles to inspect them.
struct TestEnvironment {
    let services: AppServices
    let downloads: FakeDownloadEngine
    let torrents: FakeTorrentEngine
    let scheduler: FakeScheduler
    let settingsRepository: RecordingSettingsRepository
    let queues: FakeQueueRepository
    let history: FakeHistoryRepository
    let browser: FakeBrowserController
    let database: FakeDatabase
    let updater: FakeUpdater
    let root: URL

    static func make(downloads: [DownloadItem] = [], torrents: [TorrentItem] = [],
                     settings: AppSettings = .default, history: [HistoryEntry] = [],
                     media: FakeMediaInspector = FakeMediaInspector(),
                     inspectResult: TorrentMetadataInfo? = nil,
                     updaterAvailable: Bool = false,
                     siteMedia: (any SiteMediaResolving)? = nil,
                     siteTools: (any SiteToolStatusProviding)? = nil,
                     linkGrabber: (any PageLinkGrabbing)? = nil,
                     safetyChecker: (any FileSafetyChecking)? = nil) -> TestEnvironment {
        let root = URL(fileURLWithPath: "/tmp/nexus-ui-tests-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let settingsRepository = RecordingSettingsRepository(settings)
        let downloadEngine = FakeDownloadEngine(items: downloads)
        let torrentEngine = FakeTorrentEngine(items: torrents, inspectResult: inspectResult)
        let scheduler = FakeScheduler()
        let queues = FakeQueueRepository()
        let historyRepo = FakeHistoryRepository(entries: history)
        let browser = FakeBrowserController()
        let database = FakeDatabase()
        let updater = FakeUpdater(isAvailable: updaterAvailable)
        let services = AppServices(
            paths: AppPaths(root: root),
            settings: SettingsService(repository: settingsRepository, initial: settings),
            downloads: downloadEngine, torrents: torrentEngine, scheduler: scheduler,
            categories: FakeCategoryRepository(), queues: queues, schedules: FakeScheduleRepository(),
            history: historyRepo, browser: browser, media: media, database: database,
            archives: FakeArchiveExtractor(), hasher: FakeHasher(), updater: updater,
            siteMedia: siteMedia, siteTools: siteTools, linkGrabber: linkGrabber, safetyChecker: safetyChecker)
        return TestEnvironment(services: services, downloads: downloadEngine, torrents: torrentEngine,
                               scheduler: scheduler, settingsRepository: settingsRepository, queues: queues,
                               history: historyRepo, browser: browser, database: database, updater: updater, root: root)
    }

    /// Creates and starts a model; banners stay until dismissed so tests can inspect them.
    @MainActor
    func startedModel() async -> AppModel {
        let model = AppModel(services: services)
        model.coordinator.bannerLifetime = nil
        await model.start()
        return model
    }
}

/// Polls `condition` on the main actor until it holds or `timeout` elapses.
@MainActor
func eventually(timeout: Duration = .seconds(3), _ condition: @MainActor () async -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

/// Test data.
enum Fixtures {
    static let dateBase = Date(timeIntervalSince1970: 1_750_000_000)

    static func download(_ name: String, status: DownloadStatus = .queued, total: Int64? = 1_000_000,
                         downloaded: Int64 = 0, url: String? = nil, categoryID: Int64? = nil,
                         queueID: Int64? = nil, kind: DownloadKind = .http, minutesAgo: Double = 0,
                         queuePosition: Int = 0) -> DownloadItem {
        DownloadItem(kind: kind,
                     url: URL(string: url ?? "https://example.com/files/\(name)") ?? URL(fileURLWithPath: "/"),
                     fileName: name, destinationDirectory: "/tmp/nexus-ui-dest", categoryID: categoryID,
                     queueID: queueID, queuePosition: queuePosition, status: status, totalBytes: total,
                     downloadedBytes: downloaded, createdAt: dateBase.addingTimeInterval(-minutesAgo * 60))
    }

    static func torrent(_ name: String, state: TorrentState = .downloading, isPaused: Bool = false,
                        progress: Double = 0.5, uploaded: Int64 = 0, downloaded: Int64 = 100,
                        hash: String? = nil, isPrivate: Bool = false, minutesAgo: Double = 0) -> TorrentItem {
        let h = hash ?? String(repeating: String(name.count % 10), count: 40)
        return TorrentItem(infoHash: h, infoHashV1: h, name: name, savePath: "/tmp/nexus-ui-torrents", state: state,
                           isPaused: isPaused, hasMetadata: true, protocolVersion: .v1, isPrivate: isPrivate,
                           totalWanted: 10_000_000, totalSize: 10_000_000,
                           totalWantedDone: Int64(progress * 10_000_000), progress: progress,
                           downloadedBytes: downloaded, uploadedBytes: uploaded, pieceCount: 16, pieceLength: 625_000,
                           addedAt: dateBase.addingTimeInterval(-minutesAgo * 60))
    }

    static func snapshot(for item: DownloadItem, downloaded: Int64, speed: Double,
                         status: DownloadStatus = .downloading) -> DownloadProgressSnapshot {
        let total = item.totalBytes ?? 1_000_000
        let half = total / 2
        return DownloadProgressSnapshot(
            id: item.id, status: status, downloadedBytes: downloaded, totalBytes: item.totalBytes,
            bytesPerSecond: speed, eta: speed > 0 ? Double(total - downloaded) / speed : nil, activeConnections: 2,
            segments: [SegmentProgress(index: 0, start: 0, end: half - 1, downloaded: min(half, downloaded), isActive: true),
                       SegmentProgress(index: 1, start: half, end: total - 1, downloaded: max(0, downloaded - half), isActive: true)])
    }

    static func stats(for item: TorrentItem, down: Int64, up: Int64, state: TorrentState? = nil,
                      peers: Int = 5, seeds: Int = 2) -> TorrentRuntimeStats {
        TorrentRuntimeStats(id: item.id, state: state ?? item.state, progress: item.progress, downloadRate: down, uploadRate: up,
                            connectedPeers: peers, connectedSeeds: seeds, totalSeeds: 20, totalPeers: 40,
                            totalWanted: item.totalWanted, totalWantedDone: item.totalWantedDone,
                            allTimeDownload: item.downloadedBytes, allTimeUpload: item.uploadedBytes,
                            sessionDownload: 0, sessionUpload: 0, eta: 120, distributedCopies: 1.5,
                            activeSeconds: 60, seedingSeconds: 0, errorMessage: nil)
    }

    static let metadata = TorrentMetadataInfo(
        name: "Ubuntu ISO", infoHashV1: "abcdefabcdefabcdefabcdefabcdefabcdefabcd", infoHashV2: nil, protocolVersion: .v1,
        totalSize: 3_000, pieceLength: 1024, pieceCount: 3,
        files: [TorrentFileEntry(index: 0, path: "Ubuntu/ubuntu.iso", size: 2_000),
                TorrentFileEntry(index: 1, path: "Ubuntu/README.txt", size: 500),
                TorrentFileEntry(index: 2, path: "Ubuntu/extras/notes.md", size: 400),
                TorrentFileEntry(index: 3, path: "Ubuntu/.pad/100", size: 100, isPadFile: true)],
        isPrivate: false, trackers: [["udp://tracker.example:80"]], webSeeds: [], comment: "Test",
        createdBy: "mktorrent", creationDate: dateBase)

    static let magnet = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Big%20Buck%20Bunny"

    static let peers = [
        TorrentPeerInfo(ip: "192.168.1.20", port: 51413, client: "qBittorrent 5.0", connectionType: .tcp, isSeed: true,
                        isEncrypted: true, isIncoming: false, flags: "D E", source: "dht", progress: 1,
                        downloadRate: 50_000, uploadRate: 0, totalDownloaded: 1_000_000, totalUploaded: 0),
        TorrentPeerInfo(ip: "10.0.0.7", port: 6881, client: "Transmission 4", connectionType: .utp, isSeed: false,
                        isEncrypted: false, isIncoming: true, flags: "U I", source: "pex", progress: 0.4,
                        downloadRate: 0, uploadRate: 20_000, totalDownloaded: 0, totalUploaded: 300_000),
    ]

    static let trackers = [
        TorrentTrackerInfo(url: "udp://tracker.example:80/announce", tier: 0, status: .working, message: "OK",
                           seeds: 12, peers: 40, nextAnnounce: Date().addingTimeInterval(600)),
        TorrentTrackerInfo(url: "https://backup.example/announce", tier: 1, status: .error, message: "timed out"),
    ]
}
