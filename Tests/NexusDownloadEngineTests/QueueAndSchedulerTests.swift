import Testing
import Foundation
import os
import NexusCore
import NexusNetworking
import NexusTestSupport
@testable import NexusDownloadEngine

@Suite("Queue selection")
struct QueueSelectorTests {
    private func item(_ priority: DownloadPriority = .normal, position: Int, queue: Int64 = 1,
                      status: DownloadStatus = .queued) -> DownloadItem {
        DownloadItem(url: URL(fileURLWithPath: "/x"), fileName: "f\(position)", destinationDirectory: "/tmp",
                     queueID: queue, queuePosition: position, priority: priority, status: status)
    }

    @Test("Priority first, then queue position")
    func ordering() {
        let a = item(.low, position: 0), b = item(.high, position: 5), c = item(.normal, position: 1), d = item(.normal, position: 2)
        let q = [DownloadQueueInfo(id: 1, name: "Main", maxConcurrent: 10, isDefault: true)]
        let picked = QueueSelector.itemsToStart(items: [a, b, c, d], activeIDs: [], queues: q, globalLimit: 3)
        #expect(picked == [b.id, c.id, d.id])
    }

    @Test("Global and per-queue limits are respected")
    func limits() {
        let q = [DownloadQueueInfo(id: 1, name: "Main", maxConcurrent: 2, isDefault: true),
                 DownloadQueueInfo(id: 2, name: "Night", maxConcurrent: 5, isDefault: false)]
        let main = (0..<5).map { item(position: $0) }
        let night = (0..<5).map { item(position: $0, queue: 2) }
        let picked = QueueSelector.itemsToStart(items: main + night, activeIDs: [], queues: q, globalLimit: 4)
        #expect(picked.count == 4)
        #expect(picked.filter { id in main.contains { $0.id == id } }.count == 2)
    }

    @Test("At most `siteLimit` site videos run at once; other downloads still get the free slots")
    func siteLimit() {
        let q = [DownloadQueueInfo(id: 1, name: "Main", maxConcurrent: 10, isDefault: true)]
        var sites = (0..<3).map { item(position: $0) }
        for i in sites.indices { sites[i].kind = .site }
        let http = item(position: 5)
        let picked = QueueSelector.itemsToStart(items: sites + [http], activeIDs: [], queues: q, globalLimit: 4, siteLimit: 2)
        #expect(picked == [sites[0].id, sites[1].id, http.id])
        // One site video already running: only one more may start.
        let more = QueueSelector.itemsToStart(items: sites + [http], activeIDs: [sites[0].id], queues: q, globalLimit: 4, siteLimit: 2)
        #expect(more == [sites[1].id, http.id])
        // Without a site limit, nothing changes.
        #expect(QueueSelector.itemsToStart(items: sites, activeIDs: [], queues: q, globalLimit: 4).count == 3)
    }

    @Test("Stopped queues and non-queued items are skipped")
    func stopped() {
        let q = [DownloadQueueInfo(id: 1, name: "Main", maxConcurrent: 4, isDefault: true, isRunning: false)]
        #expect(QueueSelector.itemsToStart(items: [item(position: 0)], activeIDs: [], queues: q, globalLimit: 4).isEmpty)
        let running = [DownloadQueueInfo(id: 1, name: "Main", maxConcurrent: 4, isDefault: true)]
        #expect(QueueSelector.itemsToStart(items: [item(position: 0, status: .paused)], activeIDs: [], queues: running, globalLimit: 4).isEmpty)
    }
}

@Suite("Queue processing", .serialized)
struct QueueProcessingTests {
    @Test("Never more than maxConcurrentDownloads active; all complete")
    func concurrencyCap() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server, maxConcurrent: 2)
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        var ids: [UUID] = []
        for i in 0..<5 {
            server.register(path: "/q\(i).bin", data: DeterministicData.bytes(count: 1 << 20, seed: UInt64(100 + i)),
                            options: .init(bytesPerSecond: 2 << 20))
            ids.append(try await m.add(NewDownloadRequest(url: server.url(for: "/q\(i).bin"), maxConnections: 1)).id)
        }
        var peak = 0
        while true {
            let all = await m.allDownloads()
            peak = max(peak, all.filter { $0.status.isActive }.count, await m.activeCount())
            if all.allSatisfy({ $0.status == .completed || $0.status == .failed }) { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(peak <= 2, "peak concurrency \(peak)")
        #expect(peak >= 1)
        for id in ids { #expect(await m.download(id)?.status == .completed) }
    }

    @Test("B24: raising a queue's limit starts waiting downloads right away")
    func raisedQueueLimitApplies() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server, maxConcurrent: 10)
        defer { server.stop(); h.cleanup() }
        var main = try #require(try await h.queues.fetchAll().first)
        main.maxConcurrent = 1
        _ = try await h.queues.save(main)
        let m = h.makeManager()
        try await m.start()
        for i in 0..<4 {
            server.register(path: "/s\(i).bin", data: DeterministicData.bytes(count: 2 << 20, seed: UInt64(300 + i)),
                            options: .init(bytesPerSecond: 256 << 10))
            _ = try await m.add(NewDownloadRequest(url: server.url(for: "/s\(i).bin"), maxConnections: 1))
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(await m.activeCount() == 1)
        main.maxConcurrent = 4
        _ = try await h.queues.save(main)
        try await m.queuesChanged()
        try await waitUntil("4 active", timeout: 5) { await m.activeCount() == 4 }
    }

    @Test("B26: the Mac is kept awake only while downloads run, and only when the setting is on")
    func keepAwake() async throws {
        let calls = OSAllocatedUnfairLock(initialState: (begin: 0, end: 0))
        let guardUnderTest = SleepGuard(begin: { calls.withLock { $0.begin += 1 }; return NSObject() },
                                        end: { _ in calls.withLock { $0.end += 1 } })
        guardUnderTest.update(active: true)
        guardUnderTest.update(active: true)
        #expect(guardUnderTest.isHolding)
        guardUnderTest.update(active: false)
        #expect(!guardUnderTest.isHolding)
        #expect(calls.withLock { $0 } == (1, 1))

        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        server.register(path: "/awake.bin", data: DeterministicData.bytes(count: 1 << 20, seed: 26),
                        options: .init(bytesPerSecond: 512 << 10))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/awake.bin"), maxConnections: 1))
        try await waitUntil("holding", timeout: 5) { await m.sleepGuard.isHolding }
        _ = try await waitForStatus(m, item.id, [.completed])
        try await waitUntil("released", timeout: 5) { await !m.sleepGuard.isHolding }
    }

    @Test("B27: a waiting download gets a connection even when others hold every slot")
    func fairShare() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server, maxConcurrent: 4) {
            $0.resources.maxTotalHTTPConnections = 4
            $0.downloads.adaptiveConnections = false
        }
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        let a = DeterministicData.bytes(count: 8 << 20, seed: 271)
        let b = DeterministicData.bytes(count: 1 << 20, seed: 272)
        server.register(path: "/hog.bin", data: a, options: .init(bytesPerSecond: 512 << 10))
        server.register(path: "/late.bin", data: b, options: .init(bytesPerSecond: 512 << 10))
        let hog = try await m.add(NewDownloadRequest(url: server.url(for: "/hog.bin"), maxConnections: 4))
        try await waitUntil("hog holds all slots", timeout: 5) { await m.budgetInUse() == 4 }
        let late = try await m.add(NewDownloadRequest(url: server.url(for: "/late.bin"), maxConnections: 4))
        try await waitUntil("late download makes progress", timeout: 5) {
            (await m.download(late.id)?.downloadedBytes ?? 0) > 0
        }
        #expect(await m.download(hog.id)?.status != .completed, "the late one started while the first was still running")
        let doneA = try await waitForStatus(m, hog.id, [.completed, .failed], timeout: 60)
        let doneB = try await waitForStatus(m, late.id, [.completed, .failed], timeout: 60)
        #expect(doneA.status == .completed && doneB.status == .completed)
        #expect(try EngineHarness.sha256(file: doneA.destinationURL) == EngineHarness.sha256(a))
        #expect(try EngineHarness.sha256(file: doneB.destinationURL) == EngineHarness.sha256(b))
    }

    @Test("B30: lowering a limit takes effect at once; requeued downloads keep progress and finish intact")
    func loweredLimitApplies() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server, maxConcurrent: 10)
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        var data: [UUID: Data] = [:]
        for i in 0..<4 {
            let d = DeterministicData.bytes(count: 1 << 20, seed: UInt64(400 + i))
            server.register(path: "/l\(i).bin", data: d, options: .init(bytesPerSecond: 128 << 10))
            let item = try await m.add(NewDownloadRequest(url: server.url(for: "/l\(i).bin"), maxConnections: 1))
            data[item.id] = d
        }
        try await waitUntil("4 active", timeout: 5) { await m.activeCount() == 4 }
        var main = try #require(try await h.queues.fetchAll().first)
        main.maxConcurrent = 2
        _ = try await h.queues.save(main)
        try await m.queuesChanged()
        #expect(await m.activeCount() == 2)
        for (id, d) in data {
            let done = try await waitForStatus(m, id, [.completed, .failed], timeout: 60)
            #expect(done.status == .completed)
            #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(d))
        }
    }

    @Test("B35: a crowded connection pool is shared evenly between downloads")
    func evenShare() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server, maxConcurrent: 4) {
            $0.resources.maxTotalHTTPConnections = 8
            $0.downloads.adaptiveConnections = false
        }
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        var ids: [UUID] = []
        for i in 0..<4 {
            // 64 MiB: large enough that no download finishes while the share is measured.
            server.register(path: "/e\(i).bin", data: DeterministicData.bytes(count: 64 << 20, seed: UInt64(350 + i)),
                            options: .init(bytesPerSecond: 256 << 10))
            ids.append(try await m.add(NewDownloadRequest(url: server.url(for: "/e\(i).bin"), maxConnections: 8)).id)
            if i == 0 { try await waitUntil("first takes the pool", timeout: 5) { await m.budgetInUse() == 8 } }
        }
        // The pool rebalances one connection at a time (a download above its fair share gives one
        // back), so wait until every download holds its share (8 slots / 4 = 2), however long that
        // takes on this machine; a pool that is never shared still fails here. Then let it settle.
        let all = ids
        try await waitUntil("every download holds its share of the pool", timeout: 60) {
            for id in all {
                guard let s = await m.snapshot(id), (1...2).contains(s.activeConnections) else { return false }
            }
            return true
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        var start: [Int64] = []
        for id in ids { start.append(await m.download(id)?.downloadedBytes ?? 0) }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        var bytes: [Int64] = []
        for (i, id) in ids.enumerated() { bytes.append((await m.download(id)?.downloadedBytes ?? 0) - start[i]) }
        let lo = bytes.min() ?? 0, hi = bytes.max() ?? 0
        #expect(lo > 0, "\(bytes)")
        #expect(hi <= lo * 4, "uneven: \(bytes)")
        for id in ids where await m.download(id)?.status != .completed { try? await m.cancel(id) }
    }

    @Test("N4: while offline nothing new starts; downloads wait queued and complete intact when the network returns")
    func offlineWaits() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        defer { server.stop(); h.cleanup() }
        let net = NetworkReachabilityMonitor()
        net.simulate(satisfied: false)
        let m = h.makeManager(reachability: net)
        try await m.start()
        let data = DeterministicData.bytes(count: 1 << 20, seed: 501)
        server.register(path: "/off.bin", data: data)
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/off.bin")))
        try await Task.sleep(nanoseconds: 800_000_000)
        let waiting = try #require(await m.download(item.id))
        #expect(waiting.status == .queued, "\(waiting.status)")
        #expect(await m.activeCount() == 0)
        net.simulate(satisfied: true)
        await m.networkRestored()
        let done = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
    }

    @Test("Stopped queue holds items until started")
    func stopStartQueue() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        try await m.stopQueue(1)
        server.register(path: "/held.bin", data: DeterministicData.bytes(count: 256 << 10, seed: 200))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/held.bin")))
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(await m.download(item.id)?.status == .queued)
        try await m.startQueue(1)
        let done = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(done.status == .completed)
    }

    @Test("Global speed-limit override applies to every download")
    func globalOverride() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        await m.setGlobalSpeedLimitOverride(512 << 10)
        server.register(path: "/g.bin", data: DeterministicData.bytes(count: 1536 << 10, seed: 201))
        let started = Date()
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/g.bin"), maxConnections: 4))
        _ = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(Date().timeIntervalSince(started) >= 1.8)
    }
}

// MARK: Scheduler

final class FakePowerController: SystemPowerController {
    private let calls = OSAllocatedUnfairLock<[String]>(initialState: [])
    func sleep() async throws { calls.withLock { $0.append("sleep") } }
    func shutDown() async throws { calls.withLock { $0.append("shutdown") } }
    var recorded: [String] { calls.withLock { $0 } }
}

struct FixedClock: SchedulerClock {
    let date: Date
    func now() -> Date { date }
    func sleep(seconds: TimeInterval) async throws { try await Task.sleep(nanoseconds: 3_600_000_000_000) }
}

@Suite("Download scheduler", .serialized)
struct SchedulerTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? .current
        return c
    }()

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi)) ?? Date()
    }

    private func makeScheduler(_ h: EngineHarness, _ m: DownloadManager, power: FakePowerController,
                               repo: InMemoryScheduleRepository) -> DownloadScheduler {
        DownloadScheduler(repository: repo, engine: m, queues: h.queues, power: power,
                          clock: FixedClock(date: date(2026, 1, 1, 0, 0)), calendar: calendar,
                          quitApplication: {})
    }

    @Test("Next fire date honours weekdays and one-shot dates")
    func nextFire() async throws {
        let server = LocalHTTPServer()
        let h = try await EngineHarness(server: server)
        defer { h.cleanup() }
        let s = makeScheduler(h, h.makeManager(), power: FakePowerController(), repo: InMemoryScheduleRepository())
        // 2026-01-05 is a Monday (weekday 2).
        let mondaysAt2 = DownloadSchedule(id: 1, name: "m", startMinute: 120, weekdayMask: 1 << 1)
        let after = date(2026, 1, 5, 3, 0)
        #expect(s.nextFireDate(for: mondaysAt2, after: after) == date(2026, 1, 12, 2, 0))
        let oneShot = DownloadSchedule(id: 2, name: "o", startMinute: 600, weekdayMask: 0, oneShotDate: date(2026, 1, 7, 0, 0))
        #expect(s.nextFireDate(for: oneShot, after: after) == date(2026, 1, 7, 10, 0))
        #expect(s.nextFireDate(for: oneShot, after: date(2026, 1, 8, 0, 0)) == nil)
        var disabled = mondaysAt2
        disabled.isEnabled = false
        #expect(s.nextFireDate(for: disabled, after: after) == nil)
    }

    @Test("Window starts the queue, applies and restores the bandwidth limit")
    func windowAndBandwidth() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        try await m.stopQueue(1)
        let repo = InMemoryScheduleRepository()
        _ = try await repo.save(DownloadSchedule(id: 1, name: "night", queueID: 1, startMinute: 60, stopMinute: 120,
                                                 weekdayMask: 0b111_1111, bandwidthLimit: 1 << 20))
        let s = makeScheduler(h, m, power: FakePowerController(), repo: repo)
        await s.reload()
        await s.evaluate(at: date(2026, 1, 5, 0, 30))
        #expect(try await h.queues.fetchDefault().isRunning == false)
        await s.evaluate(at: date(2026, 1, 5, 1, 0))
        #expect(try await h.queues.fetchDefault().isRunning == true)
        #expect(await m.globalLimiter.limit == 1 << 20)
        #expect(try await repo.fetchAll().first?.lastRunAt != nil)
        await s.evaluate(at: date(2026, 1, 5, 2, 0))
        #expect(try await h.queues.fetchDefault().isRunning == false)
        #expect(await m.globalLimiter.limit == 0)
        // Same occurrence never fires twice.
        await s.evaluate(at: date(2026, 1, 5, 1, 30))
        #expect(try await h.queues.fetchDefault().isRunning == false)
    }

    @Test("Post-completion action needs confirmation and can be cancelled")
    func postCompletion() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        defer { server.stop(); h.cleanup() }
        let m = h.makeManager()
        try await m.start()
        let repo = InMemoryScheduleRepository()
        _ = try await repo.save(DownloadSchedule(id: 1, name: "then sleep", queueID: 1, startMinute: 60,
                                                 weekdayMask: 0b111_1111, postCompletionAction: .sleep))
        let power = FakePowerController()
        let s = makeScheduler(h, m, power: power, repo: repo)
        await s.reload()
        let events = s.events()
        let start = date(2026, 1, 5, 1, 0)
        await s.evaluate(at: start)                       // starts the queue (empty → drained)
        await s.evaluate(at: start.addingTimeInterval(5)) // emits confirmation
        var iterator = events.makeAsyncIterator()
        var confirmationID: UUID?
        while let e = await iterator.next() {
            if case .confirmationRequired(let id, let action, _) = e {
                #expect(action == .sleep)
                confirmationID = id
                break
            }
        }
        let id = try #require(confirmationID)
        await s.respondToPendingAction(id: id, confirmed: false)
        await s.evaluate(at: start.addingTimeInterval(120))
        #expect(power.recorded.isEmpty, "cancelled action must not run")

        // Next day: let the deadline pass without cancelling.
        let next = date(2026, 1, 6, 1, 0)
        await s.evaluate(at: next)
        await s.evaluate(at: next.addingTimeInterval(5))
        #expect(power.recorded.isEmpty, "must wait for the confirmation deadline")
        await s.evaluate(at: next.addingTimeInterval(5 + DownloadScheduler.confirmationDelay + 1))
        #expect(power.recorded == ["sleep"])
    }
}
