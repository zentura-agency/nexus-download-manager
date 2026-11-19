import Foundation
import NexusCore

/// App-side browser integration: owns the IPC server, applies the capture policy,
/// tracks per-browser state and detected media, and installs native host manifests.
///
/// Composition root usage:
/// ```swift
/// let browser = BrowserIntegrationManager(
///     repository: browserRepo, settings: settings, paths: paths,
///     hostExecutableURL: Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/nexus-native-host"),
///     extensionsRootURL: Bundle.main.resourceURL?.appendingPathComponent("BrowserExtensions"),
///     appVersion: "1.0.0",
///     handlers: BrowserIntegrationHandlers(onDownload: …, onBatch: …, onOpenApp: …))
/// try await browser.start()
/// // Safari / URL scheme: application(_:open:) → await browser.handle(urlSchemeRequest: url)
/// ```
public actor BrowserIntegrationManager: BrowserIntegrationControlling {
    public nonisolated let appVersion: String
    public nonisolated let hostExecutableURL: URL
    public nonisolated let extensionsRootURL: URL?
    public nonisolated let socketURL: URL

    private let repository: any BrowserIntegrationRepository
    private let settings: SettingsService
    private let handlers: BrowserIntegrationHandlers
    private let installer: NativeHostManifestInstaller
    private let launcher: any BrowserLaunching
    /// Bundle identifier of the bundled Safari Web Extension.
    public static let safariExtensionBundleID = "com.nexusdm.NexusDownloadManager.SafariExtension"
    private let mediaBroadcaster = EventBroadcaster<[MediaCandidate]>()
    private let serverConfiguration: IPCServer.Configuration

    private var server: IPCServer?
    private var cachedStates: [BrowserKind: BrowserIntegrationState] = [:]
    private var statesLoaded = false
    private var media: DetectedMediaStore
    /// Minimum interval between persisting `lastSeenAt` for one browser.
    private let lastSeenPersistInterval: TimeInterval = 60

    /// - Parameters:
    ///   - repository: persistent per-browser state.
    ///   - settings: source of ``BrowserSettings`` (read on every request, so changes apply immediately).
    ///   - paths: app paths; the IPC socket defaults to ``AppPaths/ipcSocketURL``.
    ///   - hostExecutableURL: absolute path of `nexus-native-host` in the installed app bundle.
    ///   - extensionsRootURL: bundle `Resources/BrowserExtensions` (contains `chrome/`, `firefox/`, `safari/`).
    ///   - appVersion: reported to extensions in `pong`.
    ///   - homeDirectory: home used for native messaging manifests (injectable for tests).
    ///   - socketURL: IPC socket override (tests); nil = `paths.ipcSocketURL`.
    ///   - mediaCapacity: number of detected media candidates kept in memory.
    ///   - allowedPeerUID: uid allowed to connect to the socket (default: this process's uid).
    ///   - handlers: app callbacks.
    public init(repository: any BrowserIntegrationRepository, settings: SettingsService, paths: AppPaths,
                hostExecutableURL: URL, extensionsRootURL: URL?, appVersion: String,
                homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
                socketURL: URL? = nil, mediaCapacity: Int = 200, allowedPeerUID: uid_t = getuid(),
                launcher: any BrowserLaunching = SystemBrowserLauncher(),
                handlers: BrowserIntegrationHandlers) {
        self.repository = repository
        self.settings = settings
        self.hostExecutableURL = hostExecutableURL
        self.extensionsRootURL = extensionsRootURL
        self.appVersion = appVersion
        self.handlers = handlers
        let socket = socketURL ?? paths.ipcSocketURL
        self.socketURL = socket
        self.launcher = launcher
        self.installer = NativeHostManifestInstaller(homeDirectory: homeDirectory, hostExecutableURL: hostExecutableURL,
                                                     locateApplication: { launcher.applicationURL(bundleID: $0) })
        self.serverConfiguration = IPCServer.Configuration(socketURL: socket, allowedUID: allowedPeerUID)
        self.media = DetectedMediaStore(capacity: mediaCapacity)
    }

    // MARK: - Lifecycle

    /// Loads persisted state and starts the IPC listener. Idempotent.
    public func start() async throws {
        await loadStatesIfNeeded()
        if let server, await server.isRunning { return }
        let server = IPCServer(configuration: serverConfiguration) { [weak self] data in
            guard let self else {
                return BrowserResponseMessage(requestId: nil, response: .rejected(reason: .appUnavailable, message: "shutting down"))
                    .encodedOrFallback()
            }
            return await self.handle(message: data)
        }
        try await server.start()
        self.server = server
        await autoIntegrateIfEnabled()
    }

    /// Registers the native host with every detected Chromium-family browser and Firefox edition
    /// when `settings.browser.autoIntegrateBrowsers` is on and the host executable exists (i.e. the
    /// app runs from its bundle). Re-run at every launch so manifests follow the app if it moves.
    /// Browsers the user disabled in Nexus are skipped.
    @discardableResult
    public func autoIntegrateIfEnabled() async -> [URL] {
        guard await settings.current.browser.autoIntegrateBrowsers else { return [] }
        guard FileManager.default.isExecutableFile(atPath: hostExecutableURL.path) else {
            NexusLog.browser.info("Auto-integration skipped: native host not found (not running from the app bundle)")
            return []
        }
        await loadStatesIfNeeded()
        var written: [URL] = []
        for browser in [BrowserKind.chrome, .firefox] where currentState(browser).isEnabled {
            do {
                written += try installer.install(for: browser)
                var state = currentState(browser)
                if !state.isHostInstalled {
                    state.isHostInstalled = true
                    await store(state)
                }
            } catch {
                NexusLog.browser.error("Auto-integration for \(browser.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        NexusLog.browser.info("Auto-integration registered the native host in \(written.count, privacy: .public) location(s)")
        return written
    }

    // MARK: - Detected browsers

    public func detectedBrowsers() async -> [DetectedBrowser] {
        let fm = FileManager.default
        return BrowserCatalog.entries.compactMap { entry in
            let app = launcher.applicationURL(bundleID: entry.bundleID)
            let dataExists = entry.dataDirectory.map {
                fm.fileExists(atPath: installer.applicationSupport.appendingPathComponent($0).path)
            } ?? false
            // List installed browsers; also list ones whose data remains (the app may live elsewhere).
            guard app != nil || (dataExists && entry.family != .safari) else { return nil }
            let hostInstalled = entry.family == .safari ? true : installer.isInstalled(entry: entry)
            return DetectedBrowser(id: entry.bundleID, name: entry.name, family: entry.family, appPath: app?.path,
                                   isHostInstalled: hostInstalled, extensionsPageURL: entry.extensionsPageURL)
        } + installer.discoveredChromiumBrowsers().map { found in
            // Unlisted Chromium-based browser found by its profile folder; "appPath" is that folder.
            DetectedBrowser(id: ChromiumProfileScanner.identifier(for: found.relativePath),
                            name: "\(found.displayName) (Chromium-based)", family: .chromium,
                            appPath: installer.applicationSupport.appendingPathComponent(found.relativePath).path,
                            isHostInstalled: installer.isDiscoveredInstalled(relativePath: found.relativePath),
                            extensionsPageURL: nil)
        }
    }

    public func setUpBrowser(id: String) async throws {
        if let relativePath = ChromiumProfileScanner.relativePath(fromIdentifier: id) {
            try installer.installDiscovered(relativePath: relativePath)
            return
        }
        guard let entry = BrowserCatalog.entry(bundleID: id) else { throw NexusError.notFound("browser \(id)") }
        switch entry.family {
        case .safari:
            try await launcher.showSafariExtensionSettings(extensionBundleID: Self.safariExtensionBundleID)
        case .chromium, .firefox:
            try await installHost(for: entry.family.integrationKind)
            guard let appURL = launcher.applicationURL(bundleID: entry.bundleID) else {
                throw NexusError.notFound("\(entry.name) is not installed")
            }
            if let page = entry.extensionsPageURL.flatMap(URL.init(string:)) {
                try await launcher.open(pageURL: page, inBrowserAt: appURL)
            }
        }
    }

    /// Stops the IPC listener and removes the socket.
    public func stop() async {
        guard let server else { return }
        await server.stop()
        self.server = nil
    }

    // MARK: - BrowserIntegrationControlling

    public func states() async -> [BrowserIntegrationState] {
        await loadStatesIfNeeded()
        for browser in [BrowserKind.chrome, .firefox] {
            let installed = installer.isInstalled(for: browser)
            if var state = cachedStates[browser], state.isHostInstalled != installed {
                state.isHostInstalled = installed
                await store(state)
            }
        }
        return BrowserKind.allCases.compactMap { cachedStates[$0] }
    }

    public func installHost(for browser: BrowserKind) async throws {
        await loadStatesIfNeeded()
        try installer.install(for: browser)
        var state = currentState(browser)
        state.isHostInstalled = true
        try await persist(state)
    }

    public func uninstallHost(for browser: BrowserKind) async throws {
        await loadStatesIfNeeded()
        try installer.uninstall(for: browser)
        var state = currentState(browser)
        state.isHostInstalled = false
        try await persist(state)
    }

    public func setEnabled(_ browser: BrowserKind, enabled: Bool) async throws {
        await loadStatesIfNeeded()
        var state = currentState(browser)
        state.isEnabled = enabled
        try await persist(state)
    }

    public nonisolated func extensionDirectory(for browser: BrowserKind) -> URL? {
        guard let root = extensionsRootURL else { return nil }
        let dir = root.appendingPathComponent(browser.rawValue, isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return dir
    }

    public func isListening() async -> Bool {
        guard let server else { return false }
        return await server.isRunning
    }

    public func detectedMedia() async -> [MediaCandidate] { media.items }

    public nonisolated func mediaEvents() -> AsyncStream<[MediaCandidate]> {
        mediaBroadcaster.stream(bufferingNewest: 4)
    }

    public func clearDetectedMedia() async {
        media.clear()
        mediaBroadcaster.send([])
    }

    // MARK: - State

    private func loadStatesIfNeeded() async {
        guard !statesLoaded else { return }
        statesLoaded = true
        do {
            for state in try await repository.fetchAll() { cachedStates[state.browser] = state }
        } catch {
            NexusLog.browser.error("Cannot load browser integration state: \(error.localizedDescription, privacy: .public)")
        }
        for browser in BrowserKind.allCases where cachedStates[browser] == nil {
            cachedStates[browser] = BrowserIntegrationState(browser: browser,
                                                            isHostInstalled: installer.isInstalled(for: browser))
        }
    }

    func currentState(_ browser: BrowserKind) -> BrowserIntegrationState {
        cachedStates[browser] ?? BrowserIntegrationState(browser: browser)
    }

    func isEnabled(_ browser: BrowserKind) async -> Bool {
        await loadStatesIfNeeded()
        return currentState(browser).isEnabled
    }

    private func persist(_ state: BrowserIntegrationState) async throws {
        try await repository.save(state)
        cachedStates[state.browser] = state
    }

    /// Persists without throwing (bookkeeping updates); the in-memory state is updated either way.
    private func store(_ state: BrowserIntegrationState) async {
        cachedStates[state.browser] = state
        do { try await repository.save(state) } catch {
            NexusLog.browser.error("Cannot save browser integration state: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Records that `browser` talked to the app (throttled persistence).
    func noteSeen(_ browser: BrowserKind, extensionVersion: String?) async {
        await loadStatesIfNeeded()
        var state = currentState(browser)
        let now = Date()
        let versionChanged = extensionVersion != nil && extensionVersion != state.extensionVersion
        let stale = state.lastSeenAt.map { now.timeIntervalSince($0) >= lastSeenPersistInterval } ?? true
        guard versionChanged || stale else { return }
        state.lastSeenAt = now
        if let extensionVersion { state.extensionVersion = extensionVersion }
        await store(state)
    }

    func recordMedia(_ candidates: [MediaCandidate]) {
        if media.insert(candidates) { mediaBroadcaster.send(media.items) }
    }

    var handlerSet: BrowserIntegrationHandlers { handlers }

    func browserSettings() async -> BrowserSettings { await settings.current.browser }
}
