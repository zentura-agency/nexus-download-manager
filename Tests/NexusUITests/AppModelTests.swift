import Testing
import Foundation
@testable import NexusCore
@testable import NexusUI

/// Parent suite: everything that touches `NSApp`, the shared appearance or long-lived models runs
/// serialized to keep results deterministic.
@Suite("NexusUI stateful", .serialized)
@MainActor
struct StatefulUITests {}

extension StatefulUITests {
    @Suite("AppModel reacts to service events")
    @MainActor
    struct EventTests {
        @Test("start() loads downloads, torrents, organization data and session stats")
        func startLoads() async {
            let env = TestEnvironment.make(downloads: [Fixtures.download("a.zip"), Fixtures.download("b.mp4")],
                                           torrents: [Fixtures.torrent("Arch")])
            let model = await env.startedModel()
            defer { model.stop() }
            #expect(model.isStarted)
            #expect(model.loadState == .loaded)
            #expect(model.downloads.rows.count == 2)
            #expect(model.torrents.rows.count == 1)
            #expect(model.categories.count == CategoryClassifier.builtIn.count)
            #expect(model.queues.map(\.name) == ["Main Queue", "Night"])
            #expect(model.defaultQueueID == 1)
            #expect(model.sessionStats.dhtNodes == 42)
        }

        @Test("Download added / updated / progress / removed events update the store")
        func downloadEvents() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let item = Fixtures.download("new.zip", total: 1_000_000)
            env.downloads.emit(.added(item))
            #expect(await eventually { model.downloads.row(item.id) != nil })
            #expect(model.sidebarCounts.count(for: .downloads(.queued)) == 1)

            var running = item
            running.status = .downloading
            env.downloads.emit(.updated(running))
            #expect(await eventually { model.downloads.row(item.id)?.status == .downloading })

            env.downloads.emit(.progress([Fixtures.snapshot(for: running, downloaded: 500_000, speed: 2_000)]))
            #expect(await eventually { model.downloads.row(item.id)?.downloadedBytes == 500_000 })
            #expect(model.downloads.row(item.id)?.bytesPerSecond == 2_000)
            #expect(model.metrics.httpDownloadSpeed == 2_000)
            #expect(model.metrics.activeConnections == 2)

            var paused = running
            paused.status = .paused
            paused.downloadedBytes = 500_000
            env.downloads.emit(.updated(paused))
            #expect(await eventually { model.downloads.row(item.id)?.status == .paused })
            #expect(model.downloads.row(item.id)?.snapshot == nil, "inactive downloads drop their live snapshot")
            #expect(model.metrics.httpDownloadSpeed == 0)

            env.downloads.emit(.removed(item.id))
            #expect(await eventually { model.downloads.row(item.id) == nil })
        }

        @Test("Rapid progress events are coalesced and the latest value wins")
        func progressCoalescing() async throws {
            let item = Fixtures.download("big.iso", status: .downloading, total: 10_000)
            let env = TestEnvironment.make(downloads: [item])
            let model = await env.startedModel()
            defer { model.stop() }
            let row = try #require(model.downloads.row(item.id))
            for i in 1...40 {
                env.downloads.emit(.progress([Fixtures.snapshot(for: item, downloaded: Int64(i * 100), speed: Double(i))]))
            }
            #expect(await eventually { row.downloadedBytes == 4_000 })
            #expect(row.bytesPerSecond == 40)
        }

        @Test("Torrent added / stats / session / removed events update the store")
        func torrentEvents() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let t = Fixtures.torrent("Debian")
            env.torrents.emit(.added(t))
            #expect(await eventually { model.torrents.row(t.id) != nil })
            env.torrents.emit(.stats([Fixtures.stats(for: t, down: 7_000, up: 1_000)]))
            #expect(await eventually { model.torrents.row(t.id)?.downloadRate == 7_000 })
            #expect(model.metrics.torrentDownloadSpeed == 7_000)
            #expect(model.metrics.uploadSpeed == 1_000)
            env.torrents.emit(.sessionStats(TorrentSessionStats(dhtNodes: 99, listenPort: 7000, isListening: true)))
            #expect(await eventually { model.sessionStats.dhtNodes == 99 })
            var paused = t
            paused.state = .paused
            paused.isPaused = true
            env.torrents.emit(.updated(paused))
            #expect(await eventually { model.torrents.row(t.id)?.state == .paused })
            #expect(model.sidebarCounts.count(for: .torrents(.paused)) == 1)
            env.torrents.emit(.removed(t.id))
            #expect(await eventually { model.torrents.row(t.id) == nil })
        }

        @Test("metadataReceived opens file selection only for torrents awaiting it")
        func metadataSelection() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let waiting = UUID()
            env.torrents.emit(.metadataReceived(UUID(), Fixtures.metadata))
            model.awaitingMetadataSelection.insert(waiting)
            env.torrents.emit(.metadataReceived(waiting, Fixtures.metadata))
            #expect(await eventually { model.coordinator.sheet != nil })
            #expect(model.coordinator.sheet == .torrentFileSelection(torrentID: waiting, metadata: Fixtures.metadata))
            #expect(model.awaitingMetadataSelection.isEmpty)
        }

        @Test("Torrent errors surface as banners")
        func torrentError() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            env.torrents.emit(.error(nil, "listen failed"))
            #expect(await eventually { model.coordinator.banners.contains { $0.style == .error && $0.message.contains("listen failed") } })
        }

        @Test("Scheduler confirmation is shown and answered through the scheduler")
        func schedulerConfirmation() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let id = UUID()
            env.scheduler.emit(.confirmationRequired(id: id, action: .sleep, deadline: Date().addingTimeInterval(60)))
            #expect(await eventually { model.pendingScheduledAction?.id == id })
            await model.respondToScheduledAction(confirmed: true)
            #expect(model.pendingScheduledAction == nil)
            let responses = await env.scheduler.responses
            #expect(responses.count == 1)
            #expect(responses.first?.0 == id)
            #expect(responses.first?.1 == true)

            let other = UUID()
            env.scheduler.emit(.confirmationRequired(id: other, action: .shutdown, deadline: Date().addingTimeInterval(60)))
            #expect(await eventually { model.pendingScheduledAction?.id == other })
            env.scheduler.emit(.actionCancelled(id: other))
            #expect(await eventually { model.pendingScheduledAction == nil })
        }

        @Test("Settings changed elsewhere are applied live (torrent settings, updater)")
        func externalSettings() async throws {
            let env = TestEnvironment.make(updaterAvailable: true)
            let model = await env.startedModel()
            defer { model.stop() }
            try await env.services.settings.update { $0.torrents.enableDHT = false }
            #expect(await eventually { model.settings.torrents.enableDHT == false })
            #expect(await eventually { await env.torrents.appliedSettings.last?.enableDHT == false })
            // Applied at launch (on by default), then each change live.
            #expect(await eventually { await env.updater.automaticChecks == [true] })
            try await env.services.settings.update { $0.privacy.checkForUpdates = false }
            #expect(await eventually { await env.updater.automaticChecks == [true, false] })
            try await env.services.settings.update { $0.privacy.checkForUpdates = true }
            #expect(await eventually { await env.updater.automaticChecks == [true, false, true] })
        }

        @Test("Browser media events update detected media")
        func mediaEvents() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let candidate = MediaCandidate(url: URL(string: "https://video.example/master.m3u8")!, kind: .hls, pageTitle: "Clip")
            env.browser.mediaBroadcaster.send([candidate])
            #expect(await eventually { model.detectedMedia == [candidate] })
        }

        @Test("stop() ends subscriptions")
        func stopEndsSubscriptions() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            model.stop()
            #expect(!model.isStarted)
            #expect(await eventually { env.downloads.broadcaster.subscriberCount == 0 })
            env.downloads.emit(.added(Fixtures.download("late.zip")))
            try? await Task.sleep(for: .milliseconds(50))
            #expect(model.downloads.rows.isEmpty)
        }
    }

    @Suite("Actions call the right engine methods")
    @MainActor
    struct ActionTests {
        let running = Fixtures.download("run.zip", status: .downloading)
        let paused = Fixtures.download("paused.zip", status: .paused)
        let failed = Fixtures.download("failed.zip", status: .failed)

        @Test("Pause / resume / toggle / retry / cancel")
        func transferControls() async {
            let env = TestEnvironment.make(downloads: [running, paused, failed])
            let model = await env.startedModel()
            defer { model.stop() }
            await model.pauseDownloads([running.id, paused.id])
            await model.resumeDownloads([paused.id, running.id])
            await model.retryDownloads([failed.id, paused.id])
            await model.cancelDownloads([running.id])
            let calls = await env.downloads.calls
            #expect(calls.contains("pause:\(running.id)"))
            #expect(!calls.contains("pause:\(paused.id)"), "paused downloads can't be paused again")
            #expect(calls.contains("resume:\(paused.id)"))
            #expect(!calls.contains("resume:\(running.id)"))
            #expect(calls.contains("retry:\(failed.id)"))
            #expect(!calls.contains("retry:\(paused.id)"))
            #expect(calls.contains("cancel:\(running.id)"))

            await model.toggleDownloads([running.id, paused.id])
            let after = await env.downloads.calls
            #expect(after.filter { $0 == "pause:\(running.id)" }.count == 2)
            #expect(after.filter { $0 == "resume:\(paused.id)" }.count == 2)
        }

        @Test("Queue, priority, speed limit, rename and reorder")
        func organization() async {
            let env = TestEnvironment.make(downloads: [running, paused])
            let model = await env.startedModel()
            defer { model.stop() }
            await model.setDownloadQueue([paused.id], queueID: 2)
            await model.setDownloadPriority([paused.id], .high)
            _ = await model.setDownloadSpeedLimit([paused.id], bytesPerSecond: 2048)
            _ = await model.setDownloadSpeedLimit([running.id], bytesPerSecond: 0)
            _ = await model.renameDownload(paused.id, to: "nested/evil.zip")
            await model.reorderQueue(1, orderedIDs: [paused.id, running.id])
            let calls = await env.downloads.calls
            #expect(calls.contains("queue:2:\(paused.id)"))
            #expect(calls.contains("priority:2:\(paused.id)"))
            #expect(calls.contains("speedLimit:2048:\(paused.id)"))
            #expect(calls.contains("speedLimit:nil:\(running.id)"), "0 means unlimited")
            #expect(calls.contains("rename:evil.zip:\(paused.id)"), "names are sanitized")
            let reorders = await env.downloads.reorders
            #expect(reorders.first?.queueID == 1)
            #expect(reorders.first?.ids == [paused.id, running.id])
        }

        @Test("Removing with files asks for confirmation first")
        func removal() async throws {
            let env = TestEnvironment.make(downloads: [running, paused])
            let model = await env.startedModel()
            defer { model.stop() }
            model.requestRemoveDownloads([paused.id], deleteFiles: true)
            let request = try #require(model.coordinator.pendingDeletion)
            let callsBefore = await env.downloads.calls
            #expect(!callsBefore.contains(where: { $0.hasPrefix("remove") }))
            await model.confirmDeletion(request)
            #expect(await env.downloads.calls.contains("removeDeleting:\(paused.id)"))
            #expect(model.downloads.row(paused.id) == nil)
            #expect(model.coordinator.pendingDeletion == nil)

            model.requestRemoveDownloads([running.id], deleteFiles: false)
            #expect(await eventually { await env.downloads.calls.contains("remove:\(running.id)") })
            #expect(await eventually { model.downloads.row(running.id) == nil })
        }

        @Test("Deleting files skips confirmation when the preference is off")
        func removalWithoutConfirmation() async {
            var settings = AppSettings()
            settings.general.confirmBeforeDeletingFiles = false
            let env = TestEnvironment.make(downloads: [paused], settings: settings)
            let model = await env.startedModel()
            defer { model.stop() }
            model.requestRemoveDownloads([paused.id], deleteFiles: true)
            #expect(model.coordinator.pendingDeletion == nil)
            #expect(await eventually { await env.downloads.calls.contains("removeDeleting:\(paused.id)") })
        }

        @Test("Pause All / Resume All drive both engines")
        func globalControls() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            await model.pauseAll()
            await model.resumeAll()
            await model.retryFailed()
            #expect(await env.downloads.calls.suffix(3) == ["pauseAll", "resumeAll", "retryFailed"])
            #expect(await env.torrents.calls.suffix(2) == ["pauseAll", "resumeAll"])
        }

        @Test("Queues start and stop through the engine and persist edits")
        func queues() async throws {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let night = try #require(model.queues.first { $0.name == "Night" })
            await model.setQueueRunning(night, running: true)
            await model.setQueueRunning(night, running: false)
            #expect(await env.downloads.calls.suffix(2) == ["startQueue:2", "stopQueue:2"])
            let saved = await model.saveQueue(DownloadQueueInfo(id: 0, name: "  Weekend  ", maxConcurrent: 99, isDefault: false))
            #expect(saved)
            #expect(model.queues.contains { $0.name == "Weekend" && $0.maxConcurrent == 32 })
            if let main = model.queues.first(where: \.isDefault) { await model.deleteQueue(main) }
            #expect(model.queues.contains { $0.isDefault }, "the default queue can't be deleted")
        }

        @Test("Saving a schedule reloads the scheduler")
        func schedules() async throws {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            var draft = ScheduleDraft()
            draft.name = "Nightly"
            draft.weekdays = [2, 3]
            let ok = await model.saveSchedule(try draft.makeSchedule())
            #expect(ok)
            #expect(model.schedules.map(\.name) == ["Nightly"])
            #expect(await env.scheduler.reloadCount == 1)
            if let s = model.schedules.first {
                await model.setScheduleEnabled(s, enabled: false)
                #expect(model.schedules.first?.isEnabled == false)
                await model.deleteSchedule(s)
            }
            #expect(model.schedules.isEmpty)
            #expect(await env.scheduler.reloadCount == 3)
        }

        @Test("Torrent controls call the torrent engine")
        func torrentControls() async {
            let t = Fixtures.torrent("Arch")
            let env = TestEnvironment.make(torrents: [t])
            let model = await env.startedModel()
            defer { model.stop() }
            await model.resumeTorrents([t.id])
            await model.pauseTorrents([t.id])
            await model.stopTorrents([t.id])
            await model.recheckTorrents([t.id])
            await model.reannounceTorrents([t.id])
            await model.setSequential([t.id], enabled: true)
            await model.setTorrentPriority([t.id], download: .high, upload: .high)
            _ = await model.setTorrentLimits(t.id, download: 1024, upload: -5, maxConnections: 50)
            _ = await model.setSeedingPolicy(t.id, policy: .custom(ratio: 2, minutes: nil))
            _ = await model.addTrackers(t.id, urls: ["udp://a:1", " ", "https://b/announce"])
            _ = await model.setFilePriorities(t.id, priorities: [0: .skip])
            await model.toggleTorrents([t.id])
            let calls = await env.torrents.calls
            for expected in ["resume", "pause", "stop", "recheck", "reannounce", "sequential:true", "priority:2",
                             "limits:1024:0:50", "seeding", "trackers:2", "filePriorities"] {
                #expect(calls.contains("\(expected):\(t.id)"), "missing \(expected)")
            }
            #expect(calls.last == "pause:\(t.id)", "toggle pauses a running torrent")

            model.requestRemoveTorrents([t.id], deleteFiles: true)
            #expect(model.coordinator.pendingDeletion?.target == .torrents([t.id]))
            if let request = model.coordinator.pendingDeletion { await model.confirmDeletion(request) }
            #expect(await env.torrents.calls.last == "removeDeleting:\(t.id)")
            #expect(model.torrents.row(t.id) == nil)
        }

        @Test("Service failures are reported as banners, never swallowed")
        func failuresReported() async {
            let env = TestEnvironment.make(downloads: [running])
            let model = await env.startedModel()
            defer { model.stop() }
            await env.downloads.setFailing("pause")
            await model.pauseDownloads([running.id])
            #expect(model.coordinator.banners.count == 1)
            #expect(model.coordinator.banners.first?.style == .error)
            #expect(model.coordinator.banners.first?.title == "Pause")
        }

        @Test("Verify reports the computed hash")
        func verify() async {
            let done = Fixtures.download("done.zip", status: .completed)
            let env = TestEnvironment.make(downloads: [done])
            let model = await env.startedModel()
            defer { model.stop() }
            await model.verifyDownload(done.id)
            #expect(await env.downloads.calls.contains("verify:\(done.id)"))
            #expect(model.coordinator.banners.first?.style == .success)
        }
    }
}
