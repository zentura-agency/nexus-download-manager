import Foundation
import NexusCore
import NexusPersistence
import NexusNetworking
import NexusFileSystem
import NexusDownloadEngine
import NexusTorrent
import NexusMedia
import NexusBrowserBridge
import NexusSiteMedia
import os

/// Late-bound hand-off from browser requests (actor/background context) to the UI pop-ups.
/// The UI attaches its handlers after the model exists; until then (or headless) nothing is attached.
final class BrowserPromptSink: Sendable {
    struct Handlers: Sendable {
        var download: @Sendable (BrowserDownloadRequest) -> Void
        var media: @Sendable (MediaCandidate) -> Void
        var batch: @Sendable ([URL]) -> Void
    }
    private let handlers = OSAllocatedUnfairLock<Handlers?>(initialState: nil)
    func attach(_ h: Handlers) { handlers.withLock { $0 = h } }
    var current: Handlers? { handlers.withLock { $0 } }
}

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
    let prompts = BrowserPromptSink()
    private let autoIntegrateBrowsers: Bool

    struct Options: Sendable {
        var secrets: (any SecretStore)?
        var torrentOverrides = TorrentSessionOverrides()
        var updater: (any UpdateChecking)?
        var quitApplication: @Sendable () async -> Void = {}
        var openApplication: @Sendable () async -> Void = {}
        /// Register native hosts with installed browsers at launch (off for the headless smoke test,
        /// which must never touch real browser profiles).
        var autoIntegrateBrowsers = true
    }

    init(paths: AppPaths, appVersion: String, bundle: Bundle = .main, options: Options = Options()) throws {
        self.paths = paths
        self.autoIntegrateBrowsers = options.autoIntegrateBrowsers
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

        // Site videos: yt-dlp, Deno and ffmpeg are downloaded on first use into Tools/, verified, and
        // run as separate programs (nothing is bundled or linked). See docs/SITE_VIDEO_DESIGN.md.
        let siteSettingsService = settings
        let siteTools = ToolInstaller(paths: paths, settings: { await siteSettingsService.current.siteVideo })
        let siteRunOptions: @Sendable () async -> SiteRunOptions = {
            let s = await siteSettingsService.current
            let proxy = SiteRunOptions.proxy(from: s.downloads.proxy)
            // No global limit here: the download engine hands each site video its --limit-rate
            // (its own limit, or its share of the global or scheduled one; DownloadManager+SiteLimits).
            return SiteRunOptions(proxyURL: proxy.url, limitRateBytesPerSecond: nil,
                                  preferCompatibleMP4: s.siteVideo.preferCompatibleMP4, proxyRefusal: proxy.refusal)
        }
        let siteHandler = SiteMediaDownloadHandler(
            toolchains: siteTools, options: siteRunOptions,
            muxer: { video, audio, output in try await MediaMuxer().mux(videoURL: video, audioURL: audio, outputURL: output) },
            updater: siteTools)
        let siteResolver = SiteMediaResolver(
            toolchains: siteTools, temporaryRoot: paths.temporaryDirectory, options: siteRunOptions,
            capabilities: { toolchain in
                SitePlannerCapabilities(hasFFmpeg: toolchain.hasFFmpeg,
                                        preferCompatibleMP4: await siteSettingsService.current.siteVideo.preferCompatibleMP4,
                                        hasJSRuntime: toolchain.jsRuntime != nil)
            },
            updater: siteTools)

        let engine = DownloadManager(dependencies: DownloadEngineDependencies(
            repository: downloadRepository, queues: queues, history: history, categories: categories,
            settings: settings, paths: paths, secretStore: secretStore, hasher: HashingService(),
            mediaHandlers: [HLSDownloadHandler(fetcher: mediaClient), DASHDownloadHandler(fetcher: mediaClient), siteHandler],
            reachability: monitor))
        downloads = engine

        var torrentOverrides = options.torrentOverrides
        if torrentOverrides.proxyPassword == nil {
            torrentOverrides.proxyPassword = { try? AuthenticationManager(store: secretStore).proxyPassword() }
        }
        torrents = TorrentManager(repository: torrentRepository, settings: settings, paths: paths,
                                  history: history, overrides: torrentOverrides)

        scheduler = DownloadScheduler(repository: schedules, engine: engine, torrents: torrents, queues: queues,
                                      quitApplication: options.quitApplication)

        let hostURL = bundle.bundleURL.appendingPathComponent("Contents/MacOS/nexus-native-host")
        let extensionsURL = bundle.resourceURL?.appendingPathComponent("BrowserExtensions", isDirectory: true)
        let openApp = options.openApplication
        let prompts = self.prompts
        let settingsService = settings
        let detector = MediaDetector(fetcher: mediaClient)
        browser = BrowserIntegrationManager(
            repository: GRDBBrowserIntegrationRepository(database: database), settings: settings, paths: paths,
            hostExecutableURL: hostURL,
            extensionsRootURL: extensionsURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil },
            appVersion: appVersion,
            handlers: BrowserIntegrationHandlers(
                onDownload: { request in
                    await BrowserRequestRouter.route(request, engine: engine, prompts: prompts,
                                                     settings: settingsService, detector: detector)
                },
                onBatch: { requests in
                    // Multi-link nexusdm:// requests can come from any page or app: confirm them.
                    if requests.contains(where: { $0.origin == .urlScheme }) {
                        guard let handlers = prompts.current else {
                            return .failure(NexusError.invalidArgument("confirmation required"))
                        }
                        handlers.batch(requests.map(\.url))
                        return .success([])
                    }
                    return await BrowserRequestRouter.addBatch(requests, engine: engine)
                },
                onOpenApp: openApp))

        updater = options.updater ?? DisabledUpdater()
        services = AppServices(
            paths: paths, settings: settings, downloads: engine, torrents: torrents, scheduler: scheduler,
            categories: categories, queues: queues, schedules: schedules, history: history, browser: browser,
            media: MediaDetector(fetcher: mediaClient), database: DatabaseMaintenanceService(database: database),
            archives: ZipExtractor(), hasher: HashingService(), updater: updater,
            siteMedia: siteResolver, siteTools: siteTools,
            linkGrabber: PageLinkGrabber(userAgent: { await siteSettingsService.current.downloads.userAgent }),
            safetyChecker: FileSafetyChecker())
    }

    /// Loads settings and starts engines and listeners. Failures of optional subsystems are logged
    /// and reported; the app keeps running with the rest.
    func startServices() async -> [String] {
        var problems: [String] = []
        // Before any site run: remove cookie files and page-reading folders an interrupted run left.
        SiteMediaCleanup.sweep(temporaryRoot: paths.temporaryDirectory)
        do { try await settings.load() } catch {
            problems.append("Settings could not be loaded (defaults in use): \(error.localizedDescription)")
        }
        if !autoIntegrateBrowsers {
            do { try await settings.update { $0.browser.autoIntegrateBrowsers = false } } catch {
                problems.append("Could not disable browser auto-integration: \(error.localizedDescription)")
            }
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
    /// Applies ``BrowserRequestRouting``: pop-ups for media and (optionally) captured downloads,
    /// direct add otherwise. A prompted request is accepted (the browser's own download is cancelled)
    /// and the returned id is a placeholder; the real download is created when the user confirms.
    static func route(_ r: BrowserDownloadRequest, engine: DownloadManager, prompts: BrowserPromptSink,
                      settings: SettingsService, detector: MediaDetector) async -> Result<UUID, NexusError> {
        let handlers = prompts.current
        let decision = BrowserRequestRouting.decide(
            r, mediaKind: detector.classify(url: r.url, mimeType: r.mimeType),
            showDownloadPrompt: await settings.current.browser.showDownloadPrompt,
            uiAvailable: handlers != nil)
        switch decision {
        case .mediaPrompt(let candidate):
            handlers?.media(candidate)
            return .success(UUID())
        case .downloadPrompt:
            handlers?.download(r)
            return .success(UUID())
        case .addImmediately:
            // A program captured from the browser never starts unseen: the Download File Info
            // pop-up shows the safety check first (unless its site is trusted or warnings are off).
            let privacy = await settings.current.privacy
            if let handlers, privacy.warnRiskyDownloads,
               DownloadSafety.kind(ofFileName: r.fileName ?? r.url.lastPathComponent) == .program,
               !privacy.trustedSites.contains(DownloadSafety.registrableDomain(r.url.host ?? "")) {
                handlers.download(r)
                return .success(UUID())
            }
            return await add(r, engine: engine)
        case .reject(let reason):
            return .failure(NexusError.invalidArgument(reason))
        }
    }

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
