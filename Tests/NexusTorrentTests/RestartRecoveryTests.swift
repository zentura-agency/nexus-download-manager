import Foundation
import NexusCore
import Testing
@testable import NexusTorrent

@Suite("Pause, resume and restart recovery")
struct RestartRecoveryTests {
    @Test("partial download survives a restart via resume data and completes")
    func restartRecovery() async throws {
        let size = 4 * 1024 * 1024
        let seeder = try await TestEnv.makeSeeder(files: [("resume.bin", size)], singleFile: true,
                                                  options: .init(pieceSize: 64 * 1024, mode: .v1Only))
        let repository = InMemoryTorrentRepository()
        let history = InMemoryHistoryRepository()
        let first = try await TestEnv.makeNode(repository: repository, history: history)
        let request = AddTorrentRequest(source: .torrentFile(seeder.torrent), savePath: first.downloads.path,
                                        downloadLimit: 256 * 1024)
        let item = try await first.manager.add(request)
        try await first.manager.connectPeer(item.id, host: "127.0.0.1", port: await seeder.node.port())
        let partial = await TestEnv.waitUntil(timeout: 30) {
            guard let i = await first.item(item.id) else { return false }
            return i.progress >= 0.15
        }
        #expect(partial, "no partial progress")

        // Pause: state persists and the transfer stops.
        try await first.manager.pause(item.id)
        let pausedItem = try #require(await first.item(item.id))
        #expect(pausedItem.isPaused)
        #expect(pausedItem.state == .paused)
        try await Task.sleep(for: .seconds(1))
        let doneAtPause = await first.item(item.id)?.totalWantedDone ?? 0
        try await Task.sleep(for: .seconds(1.5))
        #expect(await first.item(item.id)?.totalWantedDone == doneAtPause, "paused torrent kept downloading")
        #expect(await first.item(item.id)?.isPaused == true)

        // Resume briefly, then pause again and shut down.
        try await first.manager.resume(item.id)
        #expect(await first.item(item.id)?.isPaused == false)
        try await first.manager.connectPeer(item.id, host: "127.0.0.1", port: await seeder.node.port())
        try await Task.sleep(for: .seconds(1))
        try await first.manager.pause(item.id)
        await first.manager.shutdown()
        let progressBefore = try #require(try await repository.fetch(id: item.id)).progress
        #expect(progressBefore > 0 && progressBefore < 1)
        let resumeURL = first.paths.torrentsDirectory.appendingPathComponent("\(item.infoHash).resume")
        let torrentURL = first.paths.torrentsDirectory.appendingPathComponent("\(item.infoHash).torrent")
        #expect(FileManager.default.fileExists(atPath: resumeURL.path))
        #expect(FileManager.default.fileExists(atPath: torrentURL.path))
        let perms = try FileManager.default.attributesOfItem(atPath: resumeURL.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        let blob = try await repository.fetchBlobReference(for: item.id)
        #expect(blob?.resumeDataPath == resumeURL.path)
        #expect((blob?.resumeDataSize ?? 0) > 0)

        // "Relaunch": same repository + paths, new manager and session.
        let second = try await TestEnv.makeNode(repository: repository, history: history, root: first.root)
        let restored = await second.manager.allTorrents()
        #expect(restored.count == 1)
        #expect(restored.first?.id == item.id)
        let resumedWithProgress = await TestEnv.waitUntil(timeout: 20) {
            guard let i = await second.item(item.id) else { return false }
            return i.totalWantedDone > 0 && i.state != .checkingResumeData && i.state != .checkingFiles
        }
        #expect(resumedWithProgress, "restored torrent should not start from zero")
        let afterRestore = try #require(await second.item(item.id))
        #expect(afterRestore.isPaused, "paused state must survive the restart")
        #expect(afterRestore.progress >= progressBefore * 0.9)

        try await second.manager.setLimits(item.id, download: 0, upload: 0, maxConnections: 0)
        try await second.manager.resume(item.id)
        try await second.manager.connectPeer(item.id, host: "127.0.0.1", port: await seeder.node.port())
        let done = await TestEnv.waitUntil(timeout: 60) { await second.item(item.id)?.state.isComplete == true }
        #expect(done)
        #expect(try TestEnv.sha256(seeder.content) == TestEnv.sha256(second.downloads.appendingPathComponent("resume.bin")))
        let final = try #require(await second.item(item.id))
        #expect(final.completedAt != nil)
        #expect(final.downloadedBytes > 0)
        await TestEnv.cleanup([second, seeder.node])
    }
}
