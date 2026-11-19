import Foundation
import NexusCore
import Testing
@testable import NexusTorrent

@Suite("Seeding policy and rate limits")
struct SeedingAndLimitsTests {
    @Test("a finished leecher seeds to a third peer and stops at its ratio limit")
    func ratioLimit() async throws {
        let seeder = try await TestEnv.makeSeeder(files: [("share.bin", 4 * 1024 * 1024)], singleFile: true)
        var leecherSettings = TestEnv.defaultSettings()
        leecherSettings.seedIndefinitely = false
        let first = try await TestEnv.makeNode(torrentSettings: leecherSettings)
        let request = AddTorrentRequest(source: .torrentFile(seeder.torrent), savePath: first.downloads.path,
                                        seedingPolicy: .custom(ratio: 0.1, minutes: nil))
        let item = try await LocalSwarmTests.download(seeder, into: first, request: request)
        #expect(await first.item(item.id)?.isPaused == false, "must keep seeding below the ratio")

        // Take the original seeder away so the third peer can only download from `first`.
        try await seeder.node.manager.pause(seeder.item.id)
        let third = try await TestEnv.makeNode()
        let thirdItem = try await third.manager.add(AddTorrentRequest(source: .torrentFile(seeder.torrent),
                                                                     savePath: third.downloads.path))
        try await third.manager.connectPeer(thirdItem.id, host: "127.0.0.1", port: await first.port())

        let uploaded = await TestEnv.waitUntil(timeout: 30) { (await first.item(item.id)?.uploadedBytes ?? 0) > 0 }
        #expect(uploaded, "first leecher should upload to the third peer")
        let stopped = await TestEnv.waitUntil(timeout: 40) { await first.item(item.id)?.isPaused == true }
        #expect(stopped, "ratio 0.1 should pause the torrent")
        let final = try #require(await first.item(item.id))
        #expect(final.state == .paused)
        #expect(Double(final.uploadedBytes) >= 0.1 * Double(final.downloadedBytes))
        #expect(await first.history.entries.contains { $0.kind == .paused && ($0.detail ?? "").contains("ratio") })
        #expect((await third.item(thirdItem.id)?.totalWantedDone ?? 0) > 0)
        await TestEnv.cleanup([third, first, seeder.node])
    }

    @Test("noSeeding pauses as soon as the download completes")
    func noSeeding() async throws {
        let seeder = try await TestEnv.makeSeeder(files: [("once.bin", 400_000)], singleFile: true)
        let leecher = try await TestEnv.makeNode()
        let request = AddTorrentRequest(source: .torrentFile(seeder.torrent), savePath: leecher.downloads.path,
                                        seedingPolicy: .noSeeding)
        let item = try await leecher.manager.add(request)
        try await leecher.manager.connectPeer(item.id, host: "127.0.0.1", port: await seeder.node.port())
        let paused = await TestEnv.waitUntil(timeout: 45) {
            guard let i = await leecher.item(item.id) else { return false }
            return i.isPaused && i.completedAt != nil
        }
        #expect(paused)
        await TestEnv.cleanup([leecher, seeder.node])
    }

    @Test("per-torrent download limit of 256 KiB/s is enforced on loopback")
    func downloadLimit() async throws {
        let size = 2 * 1024 * 1024
        let seeder = try await TestEnv.makeSeeder(files: [("limited.bin", size)], singleFile: true)
        let leecher = try await TestEnv.makeNode(overrides: .loopback(ignoreLimitsOnLocalNetwork: false))
        let started = Date()
        let request = AddTorrentRequest(source: .torrentFile(seeder.torrent), savePath: leecher.downloads.path,
                                        downloadLimit: 256 * 1024)
        let item = try await leecher.manager.add(request)
        #expect(item.downloadLimit == 256 * 1024)
        try await leecher.manager.connectPeer(item.id, host: "127.0.0.1", port: await seeder.node.port())
        let done = await TestEnv.waitUntil(timeout: 60) { await leecher.item(item.id)?.state.isComplete == true }
        let elapsed = Date().timeIntervalSince(started)
        #expect(done)
        // 2 MiB at 256 KiB/s ≈ 8 s; allow generous slack for bursts.
        #expect(elapsed >= 5, "finished too fast for the limit: \(elapsed) s")
        #expect(try TestEnv.sha256(seeder.content) == TestEnv.sha256(leecher.downloads.appendingPathComponent("limited.bin")))
        await TestEnv.cleanup([leecher, seeder.node])
    }

    @Test("seeding policy evaluation")
    func policyEvaluation() {
        var global = TorrentSettings()
        global.seedIndefinitely = false
        global.seedRatioLimit = 1.0
        global.seedTimeLimitMinutes = 10
        #expect(SeedingPolicyEvaluator.evaluate(policy: .useGlobal, global: global, ratio: 0.5, seedingSeconds: 60) == .keepSeeding)
        #expect(SeedingPolicyEvaluator.evaluate(policy: .useGlobal, global: global, ratio: 1.0, seedingSeconds: 60) != .keepSeeding)
        #expect(SeedingPolicyEvaluator.evaluate(policy: .useGlobal, global: global, ratio: 0, seedingSeconds: 600) != .keepSeeding)
        #expect(SeedingPolicyEvaluator.evaluate(policy: .unlimited, global: global, ratio: 9, seedingSeconds: 99_999) == .keepSeeding)
        #expect(SeedingPolicyEvaluator.evaluate(policy: .noSeeding, global: global, ratio: 0, seedingSeconds: 0) != .keepSeeding)
        #expect(SeedingPolicyEvaluator.evaluate(policy: .custom(ratio: nil, minutes: nil), global: global,
                                                ratio: 50, seedingSeconds: 99_999) == .keepSeeding)
        global.seedIndefinitely = true
        #expect(SeedingPolicyEvaluator.evaluate(policy: .useGlobal, global: global, ratio: 5, seedingSeconds: 99_999) == .keepSeeding)
        // qBittorrent ratio: data already on disk counts as "downloaded".
        #expect(SeedingPolicyEvaluator.ratio(upload: 100, download: 0, totalDone: 1000) == 0.1)
        #expect(SeedingPolicyEvaluator.ratio(upload: 100, download: 500, totalDone: 1000) == 0.2)
        #expect(SeedingPolicyEvaluator.ratio(upload: 0, download: 0, totalDone: 0) == 0)
        #expect(PeerManager.maskIP("192.168.1.20") == "192.168.1.*")
        #expect(TorrentPriorityMapper.maxUploads(for: .low, settings: global) == 2)
        #expect(TorrentPriorityMapper.maxUploads(for: .normal, settings: global) == global.maxUploadSlotsPerTorrent)
        #expect(TorrentPriorityMapper.maxUploads(for: .high, settings: global) == 0)
    }
}
