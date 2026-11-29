import Foundation
import NexusCore
import NexusNetworking
import NexusFileSystem

/// The HTTP/HTTPS/FTP/media download engine.
///
/// - All download records live in this actor (`items`) and are mirrored to SQLite through
///   ``DownloadRepository``. Every status change goes through ``DownloadStateMachine``.
/// - Queued downloads are started by ``QueueSelector`` subject to the global
///   `maxConcurrentDownloads`, each queue's `maxConcurrent` and the global HTTP connection
///   budget (``ConnectionBudget``).
/// - Active downloads publish batched `.progress` events at ≤ 4 Hz; segment progress is
///   persisted every `progressPersistInterval` seconds and on every stop.
///
/// Shutdown/restart policy: ``shutdown()`` stops active transfers, flushes their partial files
/// and stores them as `.queued` when `autoResumeOnLaunch` is on (otherwise `.paused`), so the
/// next ``start()`` resumes them from the persisted segments.
public actor DownloadManager: DownloadEngine {
    let deps: DownloadEngineDependencies
    let broadcaster = EventBroadcaster<DownloadEvent>()
    let stateManager: DownloadStateManager
    let budget: ConnectionBudget
    let globalLimiter = RateLimiter()
    var perDownloadLimiters: [UUID: RateLimiter] = [:]

    var items: [UUID: DownloadItem] = [:]
    var running: [UUID: RunningDownload] = [:]
    var stopIntents: [UUID: StopIntent] = [:]
    var queues: [DownloadQueueInfo] = []
    let sleepGuard = SleepGuard()
    var settings: AppSettings
    var httpClient: HTTPClient
    var speed = DownloadSpeedMonitor()
    var globalOverride: Int64?
    /// `--limit-rate` each running site video was started with (0 = unlimited); see
    /// DownloadManager+SiteLimits.swift.
    var siteRateLimits: [UUID: Int64] = [:]
    var started = false
    var lastPersist: TimeInterval = 0
    var backgroundTasks: [Task<Void, Never>] = []

    public init(dependencies: DownloadEngineDependencies) {
        self.deps = dependencies
        self.stateManager = DownloadStateManager(repository: dependencies.repository,
                                                 history: dependencies.history, events: broadcaster)
        let s = AppSettings.default
        self.settings = s
        self.budget = ConnectionBudget(capacity: s.resources.maxTotalHTTPConnections)
        self.httpClient = dependencies.makeHTTPClient(s, dependencies.secretStore)
    }

    // MARK: Lifecycle

    public nonisolated func events() -> AsyncStream<DownloadEvent> {
        broadcaster.stream(bufferingNewest: 1024)
    }

    public func start() async throws {
        guard !started else { return }
        started = true
        await apply(settings: await deps.settings.current)
        queues = try await deps.queues.fetchAll()
        let recovered = try await DownloadRecoveryManager(
            repository: deps.repository, autoResume: settings.general.autoResumeOnLaunch
        ).recover()
        for item in recovered { items[item.id] = item }
        deps.reachability?.start()
        startBackgroundTasks()
        NexusLog.download.info("download engine started with \(recovered.count, privacy: .public) downloads")
        schedule()
    }

    public func shutdown() async {
        guard started else { return }
        defer { sleepGuard.update(active: false) }
        let autoResume = settings.general.autoResumeOnLaunch
        for id in Array(running.keys) {
            stopIntents[id] = .shutdown
            await stopRunning(id)
            if var item = items[id] {
                let target: DownloadStatus = autoResume ? .queued : .paused
                if DownloadStateMachine.canTransition(from: item.status, to: target) {
                    _ = try? await stateManager.transition(&item, to: target)
                    items[id] = item
                }
            }
            stopIntents[id] = nil
        }
        for t in backgroundTasks { t.cancel() }
        backgroundTasks.removeAll()
        deps.reachability?.stop()
        started = false
        NexusLog.download.info("download engine stopped")
    }

    // MARK: Queries

    public func allDownloads() -> [DownloadItem] {
        items.values.sorted { $0.createdAt < $1.createdAt }
    }

    public func download(_ id: UUID) -> DownloadItem? { items[id] }

    public func activeCount() -> Int { running.count }

    public func snapshot(_ id: UUID) async -> DownloadProgressSnapshot? {
        guard let item = items[id] else { return nil }
        if let run = running[id], let c = run.coordinator {
            let p = await c.progress()
            let rate = speed.sample(id: id, downloaded: p.downloaded, at: MonotonicClock.now())
            return DownloadProgressSnapshot(
                id: id, status: item.status, downloadedBytes: p.downloaded, totalBytes: item.totalBytes,
                bytesPerSecond: rate, eta: SpeedMeter.eta(remaining: item.totalBytes.map { $0 - p.downloaded }, rate: rate),
                activeConnections: p.activeConnections, segments: p.segments)
        }
        let segs = (try? await deps.repository.fetchSegments(for: id)) ?? []
        return DownloadProgressSnapshot(
            id: id, status: item.status, downloadedBytes: item.downloadedBytes, totalBytes: item.totalBytes,
            bytesPerSecond: 0, eta: nil, activeConnections: 0,
            segments: segs.map { SegmentProgress(index: $0.index, start: $0.start, end: $0.end,
                                                 downloaded: $0.downloaded, isActive: false) })
    }

    public func probe(url: URL, headers: [HTTPHeader]) async throws -> RemoteResourceInfo {
        try URLValidator.validate(url)
        let (clean, user, password) = URLValidator.extractCredentials(url)
        let creds = user.map { HTTPCredentials(user: $0, password: password ?? "") }
        if clean.scheme?.lowercased() == "ftp" {
            return try await deps.ftpClient.probe(url: clean, credentials: creds)
        }
        return try await httpClient.probe(url: clean, headers: headers.filter { !$0.isSensitive },
                                          credentials: creds, userAgent: settings.downloads.userAgent)
    }

    // MARK: Adding

    public func add(_ request: NewDownloadRequest) async throws -> DownloadItem {
        try URLValidator.validate(request.url)
        let (url, urlUser, urlPassword) = URLValidator.extractCredentials(request.url)
        if settings.downloads.detectDuplicates, !request.allowDuplicate,
           let existing = try await deps.repository.findByURL(url) ?? items.values.first(where: { $0.url == url && $0.status != .cancelled }) {
            throw NexusError.duplicate(existing.fileName)
        }
        let id = UUID()
        let auth = AuthenticationManager(store: deps.secretStore)
        let hasCredentials = try auth.storeCredentials(username: request.username ?? urlUser,
                                                       password: request.password ?? urlPassword, for: id)
        var hasCookies = false
        if let cookies = request.cookies?.trimmingCharacters(in: .whitespaces), !cookies.isEmpty {
            try CookieManager(store: deps.secretStore).setCookies(cookies, for: id)
            hasCookies = true
        }
        let headers = request.headers.filter { !$0.isSensitive && HTTPHeaderManager.isSafe(name: $0.name, value: $0.value) }
        let kind: DownloadKind = request.kind == .http && url.scheme?.lowercased() == "ftp" ? .ftp : request.kind

        var info: RemoteResourceInfo?
        if kind == .http || kind == .ftp {
            do {
                info = try await probeForAdd(url: url, kind: kind, id: id, headers: headers, userAgent: request.userAgent,
                                             referrer: request.referrer, hasCookies: hasCookies)
            } catch {
                let e = NexusError.wrap(error)
                if !e.isRetryable {
                    try? auth.removeAllSecrets(for: id)
                    throw e
                }
                NexusLog.download.info("probe failed, adding anyway: \(e.localizedDescription, privacy: .public)")
            }
        }

        var name = request.fileName.map { FilenameSanitizer.sanitize($0) }
            ?? info?.suggestedFileName
            ?? FilenameSanitizer.fileName(from: info?.finalURL ?? url)
            ?? FilenameSanitizer.fallbackName
        name = FilenameSanitizer.ensureExtension(name, mimeType: info?.mimeType)
        let categories = (try? await deps.categories.fetchAll()) ?? CategoryClassifier.builtIn
        var categoryID = request.categoryID ?? CategoryClassifier.classify(fileName: name, categories: categories)
        if request.categoryID == nil, categoryID == CategoryClassifier.othersID,
           let byMime = CategoryClassifier.classify(mimeType: info?.mimeType) {
            categoryID = byMime
        }
        let directory = try deps.locations.resolveDirectory(
            explicitDirectory: request.destinationDirectory, categoryID: categoryID,
            categories: categories, settings: settings.general)
        let reserved = Set(items.values.filter { !$0.status.isFinished && $0.destinationDirectory == directory.path }.map(\.fileName))
        let fileURL = try deps.locations.resolveFileURL(directory: directory, fileName: name,
                                                         policy: settings.general.fileConflictPolicy, reservedNames: reserved)
        if let total = info?.contentLength {
            try deps.locations.ensureFreeSpace(total, at: directory)
        }
        let queueID = request.queueID ?? queues.first(where: \.isDefault)?.id
        let position = (items.values.filter { $0.queueID == queueID }.map(\.queuePosition).max() ?? -1) + 1

        var item = DownloadItem(
            id: id, kind: kind, source: request.source, url: url, finalURL: info?.finalURL, referrer: request.referrer,
            fileName: fileURL.lastPathComponent, destinationDirectory: directory.path, categoryID: categoryID,
            queueID: queueID, queuePosition: position, priority: request.priority, status: .created,
            totalBytes: info?.contentLength, maxConnections: min(32, max(1, request.maxConnections ?? settings.downloads.connectionsPerDownload)),
            supportsRanges: info.map(\.acceptsRanges), etag: info?.etag, lastModified: info?.lastModified,
            mimeType: info?.mimeType, httpStatus: info?.statusCode, expectedSHA256: request.expectedSHA256?.lowercased(),
            speedLimit: request.speedLimit, userAgent: request.userAgent, hasCredentials: hasCredentials,
            hasCookies: hasCookies, mediaVariantJSON: request.mediaVariantJSON)
        try await deps.repository.insert(item)
        try await deps.repository.replaceHeaders(headers, for: id)
        items[id] = item
        broadcaster.send(.added(item))
        await stateManager.record(.added, item: item, detail: URLValidator.redacted(url))
        try await stateManager.transition(&item, to: request.startImmediately ? .queued : .paused)
        items[id] = item
        schedule()
        return item
    }

    public func addBatch(_ requests: [NewDownloadRequest]) async throws -> [DownloadItem] {
        var added: [DownloadItem] = []
        var firstError: (any Error)?
        // Adds are serialized on the actor; the bounded part is the per-item probe.
        for request in requests {
            do {
                added.append(try await add(request))
            } catch {
                firstError = firstError ?? error
                NexusLog.download.error("batch item rejected: \(error.localizedDescription, privacy: .public)")
            }
        }
        if added.isEmpty, let firstError { throw firstError }
        return added
    }

    private func probeForAdd(url: URL, kind: DownloadKind, id: UUID, headers: [HTTPHeader], userAgent: String?,
                             referrer: URL?, hasCookies: Bool) async throws -> RemoteResourceInfo {
        let creds = try AuthenticationManager(store: deps.secretStore).credentials(for: id)
        if kind == .ftp { return try await deps.ftpClient.probe(url: url, credentials: creds) }
        let cookies = hasCookies ? try CookieManager(store: deps.secretStore).cookies(for: id) : nil
        return try await httpClient.probe(url: url, headers: headers, cookies: cookies, credentials: creds,
                                          userAgent: userAgent ?? settings.downloads.userAgent, referrer: referrer)
    }

    // MARK: Control

    public func pause(_ id: UUID) async throws {
        guard let item = items[id] else { throw NexusError.notFound("download \(id)") }
        if running[id] != nil {
            stopIntents[id] = .pause
            defer { stopIntents[id] = nil }
            try await transition(id, to: .pausing)
            await stopRunning(id)
            try await transition(id, to: .paused)
        } else {
            guard item.status == .queued || item.status == .created else {
                throw NexusError.invalidStateTransition(from: item.status.rawValue, to: DownloadStatus.paused.rawValue)
            }
            try await transition(id, to: .paused)
        }
        schedule()
    }

    public func resume(_ id: UUID) async throws {
        guard let item = items[id] else { throw NexusError.notFound("download \(id)") }
        switch item.status {
        case .created:
            try await transition(id, to: .queued)
        case .paused, .failed:
            try await transition(id, to: .resuming)
            try await transition(id, to: .queued) { $0.errorMessage = nil }
        default:
            throw NexusError.invalidStateTransition(from: item.status.rawValue, to: DownloadStatus.resuming.rawValue)
        }
        schedule()
    }

    public func cancel(_ id: UUID) async throws {
        guard items[id] != nil else { throw NexusError.notFound("download \(id)") }
        if running[id] != nil {
            stopIntents[id] = .cancel
            defer { stopIntents[id] = nil }
            await stopRunning(id)
        }
        try await transition(id, to: .cancelled)
        await discardPartialData(id)
        schedule()
    }

    public func retry(_ id: UUID) async throws {
        guard let item = items[id] else { throw NexusError.notFound("download \(id)") }
        guard item.status.canRetry else {
            throw NexusError.invalidStateTransition(from: item.status.rawValue, to: DownloadStatus.queued.rawValue)
        }
        try await transition(id, to: .queued) {
            $0.retryCount += 1
            $0.errorMessage = nil
        }
        schedule()
    }

    public func remove(_ id: UUID, deleteFile: Bool) async throws {
        guard let item = items[id] else { throw NexusError.notFound("download \(id)") }
        if running[id] != nil {
            stopIntents[id] = .remove
            await stopRunning(id)
            stopIntents[id] = nil
        }
        await discardPartialData(id)
        if deleteFile, item.status == .completed {
            try await deps.files.delete(item.destinationURL, preferTrash: true)
        }
        try await deps.repository.delete(id: id)
        try? AuthenticationManager(store: deps.secretStore).removeAllSecrets(for: id)
        items[id] = nil
        perDownloadLimiters[id] = nil
        speed.reset(id)
        broadcaster.send(.removed(id))
        await stateManager.record(.removed, item: item, detail: deleteFile ? "file deleted" : nil)
        schedule()
    }

    public func pauseAll() async {
        for id in items.values.filter({ $0.status.canPause }).map(\.id) {
            do { try await pause(id) } catch {
                NexusLog.download.error("pause all: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func resumeAll() async {
        for id in items.values.filter({ $0.status == .paused || $0.status == .created }).map(\.id) {
            do { try await resume(id) } catch {
                NexusLog.download.error("resume all: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func retryFailed() async {
        for id in items.values.filter({ $0.status == .failed }).map(\.id) {
            do { try await retry(id) } catch {
                NexusLog.download.error("retry failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Files

    public func verify(_ id: UUID) async throws -> String {
        guard var item = items[id] else { throw NexusError.notFound("download \(id)") }
        guard item.status == .completed else { throw NexusError.invalidArgument("only completed downloads can be verified") }
        let hash = try await deps.hasher.sha256(of: item.destinationURL, progress: nil)
        item.actualSHA256 = hash
        try await stateManager.save(&item)
        items[id] = item
        await stateManager.record(.verified, item: item, detail: hash)
        if let expected = item.expectedSHA256, expected.lowercased() != hash {
            throw NexusError.checksumMismatch(expected: expected, actual: hash)
        }
        return hash
    }

    public func move(_ id: UUID, toDirectory directory: String) async throws {
        guard var item = items[id] else { throw NexusError.notFound("download \(id)") }
        guard running[id] == nil else { throw NexusError.invalidArgument("pause the download before moving it") }
        let target = try PathSafety.validateDestinationDirectory(directory)
        if item.status == .completed {
            let moved = try await deps.files.move(item.destinationURL, toDirectory: target, policy: .rename)
            item.fileName = moved.lastPathComponent
        } else {
            let partial = TemporaryFileManager.partialURL(for: item.destinationURL)
            if FileManager.default.fileExists(atPath: partial.path) {
                _ = try await deps.files.move(partial, toDirectory: target, policy: .rename)
            }
        }
        item.destinationDirectory = target.path
        try await stateManager.save(&item)
        items[id] = item
        await stateManager.record(.moved, item: item, detail: target.path)
    }

    public func rename(_ id: UUID, to newName: String) async throws {
        guard var item = items[id] else { throw NexusError.notFound("download \(id)") }
        guard running[id] == nil else { throw NexusError.invalidArgument("pause the download before renaming it") }
        let name = FilenameSanitizer.sanitize(newName)
        if item.status == .completed {
            let renamed = try await deps.files.rename(item.destinationURL, to: name, policy: settings.general.fileConflictPolicy)
            item.fileName = renamed.lastPathComponent
        } else {
            let oldPartial = TemporaryFileManager.partialURL(for: item.destinationURL)
            let newDestination = try deps.locations.resolveFileURL(
                directory: URL(fileURLWithPath: item.destinationDirectory, isDirectory: true), fileName: name,
                policy: .rename)
            if FileManager.default.fileExists(atPath: oldPartial.path) {
                try FileManager.default.moveItem(at: oldPartial, to: TemporaryFileManager.partialURL(for: newDestination))
            }
            item.fileName = newDestination.lastPathComponent
        }
        try await stateManager.save(&item)
        items[id] = item
    }

    // MARK: Organization

    public func setPriority(_ id: UUID, priority: DownloadPriority) async throws {
        guard var item = items[id] else { throw NexusError.notFound("download \(id)") }
        item.priority = priority
        try await stateManager.save(&item)
        items[id] = item
        schedule()
    }

    public func setQueue(_ id: UUID, queueID: Int64) async throws {
        guard var item = items[id] else { throw NexusError.notFound("download \(id)") }
        guard queues.contains(where: { $0.id == queueID }) else { throw NexusError.notFound("queue \(queueID)") }
        item.queueID = queueID
        item.queuePosition = (items.values.filter { $0.queueID == queueID }.map(\.queuePosition).max() ?? -1) + 1
        try await stateManager.save(&item)
        items[id] = item
        schedule()
    }

    public func reorder(queueID: Int64, orderedIDs: [UUID]) async throws {
        try await deps.repository.reorder(queueID: queueID, orderedIDs: orderedIDs)
        for (position, id) in orderedIDs.enumerated() {
            guard var item = items[id], item.queueID == queueID else { continue }
            item.queuePosition = position
            items[id] = item
            broadcaster.send(.updated(item))
        }
        schedule()
    }

    public func setSpeedLimit(_ id: UUID, bytesPerSecond: Int64?) async throws {
        guard var item = items[id] else { throw NexusError.notFound("download \(id)") }
        item.speedLimit = bytesPerSecond.flatMap { $0 > 0 ? $0 : nil }
        try await stateManager.save(&item)
        items[id] = item
        await limiter(for: id).setLimit(item.speedLimit)
        // A running site video restarts (keeping its partial files) with the new --limit-rate.
        await reapplySiteLimits(onlyStricter: false)
    }

    public func setGlobalSpeedLimitOverride(_ bytesPerSecond: Int64?) async {
        let before = effectiveGlobalLimit
        globalOverride = bytesPerSecond
        await globalLimiter.setLimit(bytesPerSecond ?? settings.downloads.globalSpeedLimit)
        if effectiveGlobalLimit != before { await reapplySiteLimits(onlyStricter: false) }
    }

    public func startQueue(_ queueID: Int64) async throws {
        try await setQueueRunning(queueID, running: true)
        schedule()
    }

    public func stopQueue(_ queueID: Int64) async throws {
        try await setQueueRunning(queueID, running: false)
        let defaultID = queues.first(where: \.isDefault)?.id
        for (id, _) in running where (items[id]?.queueID ?? defaultID) == queueID {
            stopIntents[id] = .requeue
            await stopRunning(id)
            _ = try? await transition(id, to: .queued)
            stopIntents[id] = nil
        }
        schedule()
    }

    public func queuesChanged() async throws {
        queues = try await deps.queues.fetchAll()
        await enforceLimits()
        schedule()
    }

    /// A lowered limit takes effect at once (B30): downloads over it go back to "queued" with
    /// their progress kept, and resume when a slot frees.
    func enforceLimits() async {
        let over = QueueSelector.itemsOverLimit(items: Array(items.values), activeIDs: Set(running.keys),
                                                queues: queues, globalLimit: settings.downloads.maxConcurrentDownloads)
        for id in over where running[id] != nil {
            stopIntents[id] = .requeue
            await stopRunning(id)
            _ = try? await transition(id, to: .queued)
            stopIntents[id] = nil
        }
        if !over.isEmpty { NexusLog.download.info("limit lowered: requeued \(over.count) download(s)") }
    }

    private func setQueueRunning(_ queueID: Int64, running isRunning: Bool) async throws {
        guard var queue = queues.first(where: { $0.id == queueID }) else { throw NexusError.notFound("queue \(queueID)") }
        queue.isRunning = isRunning
        let saved = try await deps.queues.save(queue)
        queues = try await deps.queues.fetchAll()
        if !queues.contains(where: { $0.id == saved.id }) { queues.append(saved) }
    }

    // MARK: Internal helpers

    /// Validated status change on the authoritative record (re-read after every suspension).
    @discardableResult
    func transition(_ id: UUID, to status: DownloadStatus,
                    mutate: (inout DownloadItem) -> Void = { _ in }) async throws -> DownloadItem {
        guard var item = items[id] else { throw NexusError.notFound("download \(id)") }
        try DownloadStateMachine.validate(from: item.status, to: status)
        item.status = status
        mutate(&item)
        items[id] = item
        var copy = item
        // The state manager re-validates against the previous status; apply directly.
        copy.status = status
        copy.updatedAt = Date()
        try await deps.repository.update(copy)
        items[id]?.updatedAt = copy.updatedAt
        broadcaster.send(.updated(items[id] ?? copy))
        if let kind = DownloadStateManager.historyKind(for: status) {
            await stateManager.record(kind, item: copy, detail: status == .failed ? copy.errorMessage : nil)
        }
        return copy
    }

    func limiter(for id: UUID) -> RateLimiter {
        if let l = perDownloadLimiters[id] { return l }
        let l = RateLimiter(bytesPerSecond: items[id]?.speedLimit ?? 0)
        perDownloadLimiters[id] = l
        return l
    }

    /// Cancels a running transfer and waits until it has flushed and persisted its progress.
    func stopRunning(_ id: UUID) async {
        guard let run = running[id] else { return }
        run.task.cancel()
        await run.task.value
        running[id] = nil
        speed.reset(id)
    }

    func discardPartialData(_ id: UUID) async {
        guard let item = items[id] else { return }
        let partial = TemporaryFileManager.partialURL(for: item.destinationURL)
        if FileManager.default.fileExists(atPath: partial.path) {
            do { try FileManager.default.removeItem(at: partial) } catch {
                NexusLog.download.error("cannot delete partial file: \(error.localizedDescription, privacy: .public)")
            }
        }
        let work = mediaWorkingDirectory(id)
        if FileManager.default.fileExists(atPath: work.path) {
            try? FileManager.default.removeItem(at: work)
        }
        do { try await deps.repository.replaceSegments([], for: id) } catch {
            NexusLog.download.error("cannot clear segments: \(error.localizedDescription, privacy: .public)")
        }
        items[id]?.downloadedBytes = 0
    }

    func mediaWorkingDirectory(_ id: UUID) -> URL {
        deps.paths.temporaryDirectory.appendingPathComponent("media-\(id.uuidString)", isDirectory: true)
    }

    /// Starts as many queued downloads as the limits allow.
    func schedule() {
        guard started else { return }
        // N4: nothing new starts while offline (each would fail at once); networkRestored() schedules.
        if deps.reachability?.isSatisfied == false { updateSleepGuard(); return }
        let toStart = QueueSelector.itemsToStart(items: Array(items.values), activeIDs: Set(running.keys),
                                                 queues: queues, globalLimit: settings.downloads.maxConcurrentDownloads,
                                                 siteLimit: settings.siteVideo.maxConcurrentSiteJobs)
        for id in toStart { launch(id) }
        updateSleepGuard()
    }

    /// Connection slots currently held (tests and diagnostics).
    public func budgetInUse() async -> Int { await budget.slotsInUse }

    func updateSleepGuard() {
        sleepGuard.update(active: settings.downloads.keepAwakeWhileDownloading && !running.isEmpty)
    }

    private func launch(_ id: UUID) {
        guard running[id] == nil, let item = items[id], item.status == .queued else { return }
        // Mark running synchronously so the selector never double-starts the item.
        let task = Task { [weak self] in
            guard let self else { return }
            await self.execute(id)
        }
        running[id] = RunningDownload(task: task, coordinator: nil, progress: nil)
    }
}
