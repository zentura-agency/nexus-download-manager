import Foundation
import NexusCore
import NexusPersistence
import NexusNetworking
import NexusFileSystem
import NexusDownloadEngine
import NexusTorrent
import NexusMedia
import NexusBrowserBridge

/// Composition root: builds every concrete service once and exposes them to the UI only
/// through ``NexusCore/AppServices`` (protocols). Construction is synchronous and side-effect
/// free apart from creating the data directory and opening SQLite; network listeners start in
/// ``startServices()``.
final class DependencyContainer: Sendable {
    let paths: AppPaths
    let database: DatabaseManager
    let settings: SettingsService
    let secrets: any SecretStore
    let downloads: DownloadManager
    let torrents: TorrentManager
    let scheduler: DownloadScheduler
    let browser: BrowserIntegrationManager
    let updater: any UpdateChecking
    let services: AppServices
    let reachability: NetworkReachabilityMonitor

    struct Options: Sendable {
        var secrets: (any SecretStore)?
        var torrentOverrides = TorrentSessionOverrides()
        var updater: (any UpdateChecking)?
        var quitApplication: @Sendable () async -> Void = {}
        var openApplication: @Sendable () async -> Void = {}
    }

    init(paths: AppPaths, appVersion: String, bundle: Bundle = .main, options: Options = Options()) throws {
        self.paths = paths
        try paths.createDirectories()
        database = try DatabaseManager.open(at: paths.databaseURL)

        let settingsRepository = GRDBSettingsRepository(database: database)
        settings = SettingsService(repository: settingsRepository)
        let secretStore = options.secrets ?? KeychainSecretStore()
        secrets = secretStore

        let downloadRepository = GRDBDownloadRepository(database: database)
        let queues = GRDBQueueRepository(database: database)
        let history = GRDBHistoryRepository(database: database)
        let categories = GRDBCategoryRepository(database: database)
        let schedules = GRDBScheduleRepository(database: database)
        let torrentRepository = GRDBTorrentRepository(database: database, blobDirectory: paths.torrentsDirectory)

        // Manifests and media segments go through their own client with default settings.
        let mediaClient = HTTPClient(configuration: HTTPClientConfiguration())
        let monitor = NetworkReachabilityMonitor()
        reachability = monitor

        let engine = DownloadManager(dependencies: DownloadEngineDependencies(
            repository: downloadRepository, queues: queues, history: history, categories: categories,
            settings: settings, paths: paths, secretStore: secretStore, hasher: HashingService(),
            mediaHandlers: [HLSDownloadHandler(fetcher: mediaClient), DASHDownloadHandler(fetcher: mediaClient)],
            reachability: monitor))
        downloads = engine

        var torrentOverrides = options.torrentOverrides
        if torrentOverrides.proxyPassword == nil {
            torrentOverrides.proxyPassword = { try? AuthenticationManager(store: secretStore).proxyPassword() }
        }
        torrents = TorrentManager(repository: torrentRepository, settings: settings, paths: paths,
                                  history: history, overrides: torrentOverrides)

        scheduler = DownloadScheduler(repository: schedules, engine: engine, queues: queues,
                                      quitApplication: options.quitApplication)

        let hostURL = bundle.bundleURL.appendingPathComponent("Contents/MacOS/nexus-native-host")
        let extensionsURL = bundle.resourceURL?.appendingPathComponent("BrowserExtensions", isDirectory: true)
        let openApp = options.openApplication
        browser = BrowserIntegrationManager(
            repository: GRDBBrowserIntegrationRepository(database: database), settings: settings, paths: paths,
            hostExecutableURL: hostURL,
            extensionsRootURL: extensionsURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil },
            appVersion: appVersion,
            handlers: BrowserIntegrationHandlers(
                onDownload: { request in await BrowserRequestRouter.add(request, engine: engine) },
                onBatch: { requests in await BrowserRequestRouter.addBatch(requests, engine: engine) },
                onOpenApp: openApp))

        updater = options.updater ?? DisabledUpdater()
        services = AppServices(
            paths: paths, settings: settings, downloads: engine, torrents: torrents, scheduler: scheduler,
            categories: categories, queues: queues, schedules: schedules, history: history, browser: browser,
            media: MediaDetector(fetcher: mediaClient), database: DatabaseMaintenanceService(database: database),
            archives: ZipExtractor(), hasher: HashingService(), updater: updater)
    }

    /// Loads settings and starts engines and listeners. Failures of optional subsystems are logged
    /// and reported; the app keeps running with the rest.
    func startServices() async -> [String] {
        var problems: [String] = []
        do { try await settings.load() } catch {
            problems.append("Settings could not be loaded (defaults in use): \(error.localizedDescription)")
        }
        do { try await downloads.start() } catch {
            problems.append("Download engine failed to start: \(error.localizedDescription)")
        }
        do { try await torrents.start() } catch {
            problems.append("BitTorrent engine failed to start: \(error.localizedDescription)")
        }
        await scheduler.start()
        do { try await browser.start() } catch {
            problems.append("Browser integration listener failed to start: \(error.localizedDescription)")
        }
        for p in problems { NexusLog.app.error("\(p, privacy: .public)") }
        return problems
    }

    /// Stops everything in reverse order, flushing download progress and torrent resume data.
    func shutdown() async {
        await scheduler.stop()
        await browser.stop()
        await downloads.shutdown()
        await torrents.shutdown()
        NexusLog.app.info("all services stopped")
    }
}

/// Maps validated browser requests to engine requests.
enum BrowserRequestRouter {
    static func request(from r: BrowserDownloadRequest) -> NewDownloadRequest {
        let userAgent = r.headers.first { $0.name.lowercased() == "user-agent" }?.value
        return NewDownloadRequest(
            url: r.url, kind: .http, source: .browser, fileName: r.fileName, headers: r.headers,
            cookies: r.cookies, referrer: r.referrer ?? r.pageURL, userAgent: userAgent,
            startImmediately: true,
            // The user just asked the browser for this file: never reject it as a duplicate.
            allowDuplicate: true)
    }

    static func add(_ r: BrowserDownloadRequest, engine: DownloadManager) async -> Result<UUID, NexusError> {
        do {
            return .success(try await engine.add(request(from: r)).id)
        } catch {
            return .failure(NexusError.wrap(error))
        }
    }

    static func addBatch(_ rs: [BrowserDownloadRequest], engine: DownloadManager) async -> Result<[UUID], NexusError> {
        do {
            return .success(try await engine.addBatch(rs.map(request(from:))).map(\.id))
        } catch {
            return .failure(NexusError.wrap(error))
        }
    }
}
