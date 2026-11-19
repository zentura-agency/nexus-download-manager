import Foundation
import NexusCore

/// Time-based queue scheduler.
///
/// For each enabled schedule an *occurrence* starts at `startMinute` on matching weekdays (or on
/// the one-shot date). At the start the schedule's queue is started and its bandwidth limit (if
/// any) is applied as the engine's global override. If `stopMinute` is set the window ends then:
/// the queue is stopped and the override restored. When a started queue has no queued or active
/// downloads left and the schedule has a post-completion action, a confirmation event is emitted;
/// the action runs only after its 60 s deadline passes without the user cancelling it.
///
/// Evaluation is a pure step (``evaluate(at:)``) driven by a loop, so tests can drive time.
public actor DownloadScheduler: DownloadScheduling {
    public static let confirmationDelay: TimeInterval = 60

    private let repository: any ScheduleRepository
    private let engine: any DownloadEngine
    /// Optional torrent engine: schedule bandwidth limits apply to torrents too.
    private let torrents: (any TorrentEngine)?
    private let queues: any QueueRepository
    private let power: any SystemPowerController
    private let clock: any SchedulerClock
    private let calendar: Calendar
    private let quitApplication: @Sendable () async -> Void
    private let broadcaster = EventBroadcaster<SchedulerEvent>()

    private var schedules: [DownloadSchedule] = []
    /// Active windows: schedule id → (occurrence end, queue id).
    private var activeWindows: [Int64: (end: Date?, queueID: Int64)] = [:]
    private var awaitingDrain: [Int64: Int64] = [:] // schedule → queue
    private var pending: [UUID: (action: PostCompletionAction, deadline: Date)] = [:]
    private var loop: Task<Void, Never>?

    public init(repository: any ScheduleRepository, engine: any DownloadEngine, torrents: (any TorrentEngine)? = nil,
                queues: any QueueRepository,
                power: any SystemPowerController = AppleScriptPowerController(),
                clock: any SchedulerClock = SystemSchedulerClock(), calendar: Calendar = .current,
                quitApplication: @escaping @Sendable () async -> Void) {
        self.repository = repository
        self.engine = engine
        self.torrents = torrents
        self.queues = queues
        self.power = power
        self.clock = clock
        self.calendar = calendar
        self.quitApplication = quitApplication
    }

    public nonisolated func events() -> AsyncStream<SchedulerEvent> { broadcaster.stream(bufferingNewest: 64) }

    public func start() async {
        await reload()
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.evaluate(at: await self.currentDate())
                try? await self.sleepUntilNextCheck()
            }
        }
    }

    public func stop() async {
        loop?.cancel()
        loop = nil
    }

    public func reload() async {
        do {
            schedules = try await repository.fetchAll()
        } catch {
            NexusLog.scheduler.error("cannot load schedules: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func respondToPendingAction(id: UUID, confirmed: Bool) async {
        guard let entry = pending[id] else { return }
        pending[id] = nil
        if confirmed {
            await perform(entry.action)
        } else {
            broadcaster.send(.actionCancelled(id: id))
            NexusLog.scheduler.info("post-completion action cancelled by the user")
        }
    }

    // MARK: Time computation

    public nonisolated func nextFireDate(for schedule: DownloadSchedule, after date: Date) -> Date? {
        guard schedule.isEnabled else { return nil }
        for dayOffset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: date)),
                  let start = occurrenceStart(schedule, onDayStarting: day) else { continue }
            if start > date { return start }
        }
        return nil
    }

    /// Start of the occurrence on the given day, if the schedule runs that day.
    nonisolated func occurrenceStart(_ schedule: DownloadSchedule, onDayStarting day: Date) -> Date? {
        if schedule.weekdayMask == 0 {
            guard let oneShot = schedule.oneShotDate, calendar.isDate(oneShot, inSameDayAs: day) else { return nil }
        } else {
            guard schedule.runsOn(weekday: calendar.component(.weekday, from: day)) else { return nil }
        }
        let minute = min(1439, max(0, schedule.startMinute))
        return calendar.date(byAdding: .minute, value: minute, to: day)
    }

    nonisolated func occurrenceEnd(_ schedule: DownloadSchedule, start: Date) -> Date? {
        guard let stop = schedule.stopMinute else { return nil }
        let day = calendar.startOfDay(for: start)
        guard var end = calendar.date(byAdding: .minute, value: min(1439, max(0, stop)), to: day) else { return nil }
        if end <= start, let next = calendar.date(byAdding: .day, value: 1, to: end) { end = next }
        return end
    }

    // MARK: Evaluation step

    /// One deterministic scheduling step at `date`.
    public func evaluate(at date: Date) async {
        for schedule in schedules where schedule.isEnabled {
            await evaluateWindow(schedule, at: date)
        }
        // Windows of deleted/disabled schedules end.
        for (id, window) in activeWindows where !schedules.contains(where: { $0.id == id && $0.isEnabled }) {
            await endWindow(id, queueID: window.queueID)
        }
        await checkDrained(at: date)
        await firePendingActions(at: date)
    }

    private func evaluateWindow(_ schedule: DownloadSchedule, at date: Date) async {
        if let window = activeWindows[schedule.id] {
            if let end = window.end, date >= end { await endWindow(schedule.id, queueID: window.queueID) }
            return
        }
        // Look at today's and yesterday's occurrence (windows may cross midnight).
        let today = calendar.startOfDay(for: date)
        for dayOffset in [0, -1] {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today),
                  let start = occurrenceStart(schedule, onDayStarting: day), start <= date else { continue }
            if let last = schedule.lastRunAt, last >= start { continue }
            let end = occurrenceEnd(schedule, start: start)
            // Without a stop time the occurrence only fires within a minute of its start.
            let inWindow = end.map { date < $0 } ?? (date.timeIntervalSince(start) < 60)
            guard inWindow else { continue }
            await beginWindow(schedule, end: end, at: date)
            return
        }
    }

    private func beginWindow(_ schedule: DownloadSchedule, end: Date?, at date: Date) async {
        guard let queueID = await resolveQueue(schedule.queueID) else { return }
        do {
            try await engine.startQueue(queueID)
        } catch {
            NexusLog.scheduler.error("cannot start queue: \(error.localizedDescription, privacy: .public)")
            return
        }
        if let limit = schedule.bandwidthLimit {
            await engine.setGlobalSpeedLimitOverride(limit)
            await torrents?.setGlobalDownloadLimitOverride(limit)
        }
        activeWindows[schedule.id] = (end, queueID)
        // Windows without a stop time end when their queue drains (that also restores the limit).
        if schedule.postCompletionAction != .none || end == nil { awaitingDrain[schedule.id] = queueID }
        var updated = schedule
        updated.lastRunAt = date
        if let idx = schedules.firstIndex(where: { $0.id == schedule.id }) { schedules[idx] = updated }
        do { try await repository.save(updated) } catch {
            NexusLog.scheduler.error("cannot save schedule: \(error.localizedDescription, privacy: .public)")
        }
        broadcaster.send(.scheduleStarted(scheduleID: schedule.id))
        NexusLog.scheduler.info("schedule \(schedule.id, privacy: .public) started queue \(queueID, privacy: .public)")
    }

    private func endWindow(_ scheduleID: Int64, queueID: Int64) async {
        activeWindows[scheduleID] = nil
        awaitingDrain[scheduleID] = nil
        if let schedule = schedules.first(where: { $0.id == scheduleID }), schedule.stopMinute != nil {
            do { try await engine.stopQueue(queueID) } catch {
                NexusLog.scheduler.error("cannot stop queue: \(error.localizedDescription, privacy: .public)")
            }
        }
        if !activeWindows.keys.contains(where: { id in schedules.first { $0.id == id }?.bandwidthLimit != nil }) {
            await engine.setGlobalSpeedLimitOverride(nil)
            await torrents?.setGlobalDownloadLimitOverride(nil)
        }
        broadcaster.send(.scheduleStopped(scheduleID: scheduleID))
    }

    private func checkDrained(at date: Date) async {
        guard !awaitingDrain.isEmpty else { return }
        let all = await engine.allDownloads()
        let defaultQueue = try? await queues.fetchDefault()
        for (scheduleID, queueID) in awaitingDrain {
            let busy = all.contains { item in
                (item.queueID ?? defaultQueue?.id) == queueID && (item.status == .queued || item.status.isActive)
            }
            guard !busy, let schedule = schedules.first(where: { $0.id == scheduleID }) else { continue }
            awaitingDrain[scheduleID] = nil
            if let window = activeWindows[scheduleID], window.end == nil {
                await endWindow(scheduleID, queueID: window.queueID)
            }
            guard schedule.postCompletionAction != .none else { continue }
            let id = UUID()
            let deadline = date.addingTimeInterval(Self.confirmationDelay)
            pending[id] = (schedule.postCompletionAction, deadline)
            broadcaster.send(.confirmationRequired(id: id, action: schedule.postCompletionAction, deadline: deadline))
            NexusLog.scheduler.info("queue drained; \(schedule.postCompletionAction.rawValue, privacy: .public) pending confirmation")
        }
    }

    private func firePendingActions(at date: Date) async {
        for (id, entry) in pending where date >= entry.deadline {
            pending[id] = nil
            await perform(entry.action)
        }
    }

    private func perform(_ action: PostCompletionAction) async {
        do {
            switch action {
            case .none: return
            case .quitApplication: await quitApplication()
            case .sleep: try await power.sleep()
            case .shutdown: try await power.shutDown()
            }
        } catch {
            NexusLog.scheduler.error("post-completion action failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func resolveQueue(_ id: Int64?) async -> Int64? {
        if let id { return id }
        return try? await queues.fetchDefault().id
    }

    // MARK: Loop timing

    private func currentDate() -> Date { clock.now() }

    var pendingActionCount: Int { pending.count }
    var activeWindowCount: Int { activeWindows.count }

    private func sleepUntilNextCheck() async throws {
        let now = clock.now()
        var next = now.addingTimeInterval(30)
        for s in schedules {
            if let d = nextFireDate(for: s, after: now), d < next { next = d }
        }
        for (_, w) in activeWindows { if let e = w.end, e < next { next = e } }
        for (_, p) in pending where p.deadline < next { next = p.deadline }
        if !awaitingDrain.isEmpty { next = min(next, now.addingTimeInterval(5)) }
        try await clock.sleep(seconds: max(1, next.timeIntervalSince(now) + 0.5))
    }
}
