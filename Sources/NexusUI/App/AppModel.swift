import Foundation
import Observation
import NexusCore

/// Initial data loading state.
enum LoadState: Equatable, Sendable { case idle, loading, loaded }

/// A scheduler post-completion action (sleep, shutdown, quit) awaiting the user's confirmation.
struct PendingScheduledAction: Identifiable, Equatable, Sendable {
    let id: UUID
    let action: PostCompletionAction
    let deadline: Date
}

/// Root observable state of the user interface.
///
/// `AppModel` owns the id-keyed download/torrent stores, organization data (categories, queues,
/// schedules), the current settings and the navigation coordinator. It subscribes to every service
/// event stream in ``start()`` and exposes small, intention-revealing actions used by the views.
/// All service calls go through ``AppServices``; failures are logged and surfaced as banners.
@MainActor @Observable
public final class AppModel {
    /// Service graph built by the composition root.
    public let services: AppServices
    /// Version string shown in Settings and the About section.
    public var appVersion: String
    /// Stores (non-nil) or deletes (nil) the proxy password. Set by the composition root, which
    /// owns Keychain access; the UI never touches Keychain directly. When nil, the proxy password
    /// field is disabled with an explanation.
    public var savePassword: (@Sendable (String?) async throws -> Void)?
    /// Current settings (kept in sync with `SettingsService.changes()`).
    public internal(set) var settings: AppSettings
    /// Whether ``start()`` has run.
    public private(set) var isStarted = false

    let coordinator: AppCoordinator
    let downloads: DownloadStore
    let torrents: TorrentStore
    let speedHistory: SpeedHistory
    let theme: ThemeManager
    let notifications: NotificationManager
    let downloadList: DownloadListViewModel
    let torrentList: TorrentListViewModel
    let settingsWriter: SerialSettingsWriter

    var categories: [DownloadCategory] = CategoryClassifier.builtIn
    var queues: [DownloadQueueInfo] = []
    var schedules: [DownloadSchedule] = []
    var recentHistory: [HistoryEntry] = []
    var sessionStats = TorrentSessionStats()
    var detectedMedia: [MediaCandidate] = []
    var loadState: LoadState = .idle
    var pendingScheduledAction: PendingScheduledAction?
    /// Magnet torrents whose file selection sheet opens when metadata arrives.
    var awaitingMetadataSelection: Set<UUID> = []

    /// Minimum interval between progress UI updates (≤ 4 Hz).
    static let progressFlushInterval: TimeInterval = 0.25

    /// Floating IDM-style prompts for browser captures and page media.
    @ObservationIgnored let promptPresenter = DownloadPromptPresenter()
    /// Results of the post-download safety checks (see AppModel+Safety.swift).
    let safetyReports: SafetyReportStore
    @ObservationIgnored private var subscriptions: [Task<Void, Never>] = []
    @ObservationIgnored private var pendingSnapshots: [UUID: DownloadProgressSnapshot] = [:]
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var lastFlush: TimeInterval = 0
    @ObservationIgnored private var historyRefreshTask: Task<Void, Never>?
    @ObservationIgnored var appliedSettings: AppSettings

    /// Creates the model. Call ``start()`` once the window is about to appear.
    public init(services: AppServices) {
        self.services = services
        self.appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
        self.settings = .default
        self.appliedSettings = .default
        self.coordinator = AppCoordinator()
        self.safetyReports = SafetyReportStore(directory: services.paths.root)
        self.downloads = DownloadStore()
        self.torrents = TorrentStore()
        self.speedHistory = SpeedHistory()
        self.theme = ThemeManager()
        self.notifications = NotificationManager()
        self.downloadList = DownloadListViewModel()
        self.torrentList = TorrentListViewModel()
        self.settingsWriter = SerialSettingsWriter()
    }

    /// Loads the initial data (settings, downloads, torrents, categories, queues, schedules, history,
    /// detected media) and subscribes to `DownloadEngine.events()`, `TorrentEngine.events()`,
    /// `SettingsService.changes()`, scheduler events and browser `mediaEvents()`.
    /// Engines are expected to be started by the composition root. Calling it again is a no-op.
    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        subscribe()
        await reloadAll()
        await applyHistoryRetention(days: settings.privacy.historyRetentionDays)
        startSampler()
        startClipboardMonitor()
    }

    /// Whether the app should quit when its last window closes (false while it lives in the menu
    /// bar). Return this from `NSApplicationDelegate.applicationShouldTerminateAfterLastWindowClosed`.
    public var shouldTerminateAfterLastWindowClosed: Bool {
        !settings.general.keepRunningInMenuBar
    }

    /// Registers a long-running task cancelled by ``stop()``.
    func addSubscription(_ task: Task<Void, Never>) {
        subscriptions.append(task)
    }

    /// Cancels all event subscriptions and timers (call when the app terminates).
    public func stop() {
        subscriptions.forEach { $0.cancel() }
        subscriptions.removeAll()
        flushTask?.cancel()
        flushTask = nil
        historyRefreshTask?.cancel()
        historyRefreshTask = nil
        isStarted = false
    }

    // MARK: - Loading

    /// Re-reads every data source (initial load and after a database restore).
    func reloadAll() async {
        loadState = .loading
        let current = await services.settings.current
        applyLoadedSettings(current)
        downloads.replaceAll(await services.downloads.allDownloads())
        torrents.replaceAll(await services.torrents.allTorrents())
        await reloadCategories()
        await reloadQueues()
        await reloadSchedules()
        await refreshHistory()
        detectedMedia = await services.browser.detectedMedia()
        sessionStats = await services.torrents.sessionStats()
        loadState = .loaded
    }

    private func applyLoadedSettings(_ value: AppSettings) {
        settings = value
        appliedSettings = value
        theme.apply(value.general.theme)
        // Update checks follow the setting from launch (Sparkle: the GitHub release feed, daily).
        if services.updater.isAvailable {
            let enabled = value.privacy.checkForUpdates
            Task { await services.updater.setAutomaticChecks(enabled) }
        }
    }

    func reloadCategories() async {
        do {
            let loaded = try await services.categories.fetchAll()
            categories = loaded.isEmpty ? CategoryClassifier.builtIn : loaded.sorted { $0.sortOrder < $1.sortOrder }
        } catch {
            coordinator.report(error, context: "Loading categories")
        }
    }

    func reloadQueues() async {
        do {
            queues = try await services.queues.fetchAll().sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
        } catch {
            coordinator.report(error, context: "Loading queues")
        }
    }

    func reloadSchedules() async {
        do {
            schedules = try await services.schedules.fetchAll()
        } catch {
            coordinator.report(error, context: "Loading schedules")
        }
    }

    func refreshHistory() async {
        do {
            recentHistory = try await services.history.fetchRecent(limit: 25)
        } catch {
            coordinator.report(error, context: "Loading recent activity")
        }
    }

    // MARK: - Derived state

    var defaultQueueID: Int64? { queues.first(where: \.isDefault)?.id }

    var metrics: DashboardMetrics {
        DashboardMetrics.compute(downloads: downloads.rows, torrents: torrents.rows)
    }

    var sidebarCounts: SidebarCounts {
        SidebarCounts.compute(downloads: downloads.items,
                              torrents: torrents.rows.map { (state: $0.state, isPaused: $0.item.isPaused) },
                              categories: categories)
    }

    func category(_ id: Int64?) -> DownloadCategory? {
        guard let id else { return nil }
        return categories.first { $0.id == id }
    }

    func queueName(_ id: Int64?) -> String {
        let resolved = id ?? defaultQueueID
        return queues.first { $0.id == resolved }?.name ?? "Main Queue"
    }

    // MARK: - Error handling

    /// Runs a service call, reporting any failure as a banner. Returns true on success.
    @discardableResult
    func perform(_ context: String, _ operation: () async throws -> Void) async -> Bool {
        do {
            try await operation()
            return true
        } catch {
            coordinator.report(error, context: context)
            return false
        }
    }

    // MARK: - Subscriptions

    private func subscribe() {
        let downloadEvents = services.downloads.events()
        let torrentEvents = services.torrents.events()
        let settingsChanges = services.settings.changes()
        let schedulerEvents = services.scheduler.events()
        let mediaEvents = services.browser.mediaEvents()

        subscriptions.append(Task { [weak self] in
            for await event in downloadEvents {
                guard let self else { return }
                self.handle(event)
            }
        })
        subscriptions.append(Task { [weak self] in
            for await event in torrentEvents {
                guard let self else { return }
                self.handle(event)
            }
        })
        subscriptions.append(Task { [weak self] in
            for await value in settingsChanges {
                guard let self else { return }
                await self.applySettingsChange(value)
            }
        })
        subscriptions.append(Task { [weak self] in
            for await event in schedulerEvents {
                guard let self else { return }
                self.handle(event)
            }
        })
        subscriptions.append(Task { [weak self] in
            for await media in mediaEvents {
                guard let self else { return }
                self.detectedMedia = media
            }
        })
    }

    private func startSampler() {
        subscriptions.append(Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                let m = self.metrics
                self.speedHistory.append(download: m.totalDownloadSpeed, upload: m.uploadSpeed)
            }
        })
    }

    // MARK: - Event handling

    func handle(_ event: DownloadEvent) {
        switch event {
        case .added(let item):
            downloads.upsert(item)
            scheduleHistoryRefresh()
        case .updated(let item):
            let previous = downloads.upsert(item)
            if !item.status.isActive { pendingSnapshots[item.id] = nil }
            if let previous, previous.status != item.status {
                scheduleHistoryRefresh()
                if item.status == .completed {
                    postNotification(.completed, title: "Download complete", body: item.fileName)
                    checkCompletedDownload(item)
                } else if item.status == .failed {
                    postNotification(.failed, title: "Download failed",
                                     body: [item.fileName, item.errorMessage].compactMap { $0 }.joined(separator: " — "))
                }
            }
        case .progress(let snapshots):
            enqueueProgress(snapshots)
        case .removed(let id):
            downloads.remove(id)
            safetyReports.remove(id)
            pendingSnapshots[id] = nil
            coordinator.downloadSelection.remove(id)
            scheduleHistoryRefresh()
        }
    }

    func handle(_ event: TorrentEvent) {
        switch event {
        case .added(let item):
            torrents.upsert(item)
            scheduleHistoryRefresh()
        case .updated(let item):
            torrents.upsert(item)
        case .stats(let stats):
            torrents.apply(stats)
        case .sessionStats(let stats):
            sessionStats = stats
        case .metadataReceived(let id, let info):
            if awaitingMetadataSelection.remove(id) != nil {
                coordinator.present(.torrentFileSelection(torrentID: id, metadata: info))
            }
        case .finished(let id):
            scheduleHistoryRefresh()
            postNotification(.completed, title: "Torrent complete", body: torrents.row(id)?.item.name ?? "A torrent finished downloading.")
        case .removed(let id):
            torrents.remove(id)
            coordinator.torrentSelection.remove(id)
            awaitingMetadataSelection.remove(id)
            scheduleHistoryRefresh()
        case .error(let id, let message):
            let name = id.flatMap { torrents.row($0)?.item.name }
            coordinator.report(NexusError.torrent(message), context: name ?? "BitTorrent")
            postNotification(.failed, title: "Torrent error", body: [name, message].compactMap { $0 }.joined(separator: " — "))
        }
    }

    func handle(_ event: SchedulerEvent) {
        switch event {
        case .confirmationRequired(let id, let action, let deadline):
            pendingScheduledAction = PendingScheduledAction(id: id, action: action, deadline: deadline)
        case .actionCancelled(let id):
            if pendingScheduledAction?.id == id { pendingScheduledAction = nil }
        case .scheduleStarted(let scheduleID), .scheduleStopped(let scheduleID):
            let name = schedules.first { $0.id == scheduleID }?.name ?? "Schedule"
            let started: Bool
            if case .scheduleStarted = event { started = true } else { started = false }
            coordinator.inform(name, started ? "Schedule started its queue." : "Schedule stopped its queue.")
            Task { await self.reloadQueues() }
        }
    }

    /// Applies a settings value broadcast by `SettingsService` (from any writer) to the running app.
    func applySettingsChange(_ value: AppSettings) async {
        let previous = appliedSettings
        appliedSettings = value
        settings = value
        if previous.general.theme != value.general.theme { theme.apply(value.general.theme) }
        if previous.torrents != value.torrents { await services.torrents.apply(settings: value.torrents) }
        if previous.privacy.checkForUpdates != value.privacy.checkForUpdates, services.updater.isAvailable {
            await services.updater.setAutomaticChecks(value.privacy.checkForUpdates)
        }
        if previous.privacy.historyRetentionDays != value.privacy.historyRetentionDays {
            await applyHistoryRetention(days: value.privacy.historyRetentionDays)
        }
    }

    func applyHistoryRetention(days: Int) async {
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        if await perform("Applying history retention", { try await services.history.purge(olderThan: cutoff) }) {
            await refreshHistory()
        }
    }

    // MARK: - Progress coalescing (≤ 4 Hz)

    private func enqueueProgress(_ snapshots: [DownloadProgressSnapshot]) {
        for s in snapshots { pendingSnapshots[s.id] = s }
        guard flushTask == nil else { return }
        let wait = Self.progressFlushInterval - (MonotonicClock.now() - lastFlush)
        if wait <= 0 {
            flushProgress()
            return
        }
        flushTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            self?.flushProgress()
        }
    }

    private func flushProgress() {
        flushTask = nil
        lastFlush = MonotonicClock.now()
        guard !pendingSnapshots.isEmpty else { return }
        let batch = Array(pendingSnapshots.values)
        pendingSnapshots.removeAll(keepingCapacity: true)
        downloads.apply(batch)
    }

    // MARK: - Helpers

    private func scheduleHistoryRefresh() {
        guard historyRefreshTask == nil else { return }
        historyRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self else { return }
            self.historyRefreshTask = nil
            await self.refreshHistory()
        }
    }

    private func postNotification(_ kind: NotificationManager.Kind, title: String, body: String) {
        let enabled = settings.general.showNotifications
        Task { await notifications.notify(kind, title: title, body: body, enabled: enabled) }
    }
}
