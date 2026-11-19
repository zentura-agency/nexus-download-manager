import Foundation
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusTorrent

@Suite("Tracker announces")
struct TrackerTests {
    /// Seeder announces to the local tracker; the leecher finds it only through the tracker.
    /// The leecher starts throttled so its live peer list can be sampled mid-transfer.
    static func trackerSwarm(isPrivate: Bool) async throws
        -> (LocalTracker, Seeder, TestNode, TorrentItem, [TorrentPeerInfo])
    {
        let tracker = LocalTracker(interval: 5)
        try await tracker.start()
        let seeder = try await TestEnv.makeSeeder(
            files: [("tracked.bin", 3 * 1024 * 1024)], singleFile: true,
            options: .init(isPrivate: isPrivate, mode: .v1Only, trackers: [[tracker.announceURL]]))
        let v1 = try #require(seeder.item.infoHashV1)
        let registered = await TestEnv.waitUntil(timeout: 20) { !tracker.peers(forInfoHash: v1).isEmpty }
        #expect(registered, "seeder never announced")
        let leecher = try await TestEnv.makeNode()
        let item = try await leecher.manager.add(AddTorrentRequest(source: .torrentFile(seeder.torrent),
                                                                  savePath: leecher.downloads.path,
                                                                  downloadLimit: 256 * 1024))
        let connected = await TestEnv.waitUntil(timeout: 30) {
            !((try? await leecher.manager.peers(item.id)) ?? []).isEmpty
        }
        #expect(connected, "leecher found no peer through the tracker")
        let livePeers = try await leecher.manager.peers(item.id)
        try await leecher.manager.setLimits(item.id, download: 0, upload: 0, maxConnections: 0)
        let done = await TestEnv.waitUntil(timeout: 60) { await leecher.item(item.id)?.state.isComplete == true }
        #expect(done, "leecher did not complete through the tracker")
        return (tracker, seeder, leecher, item, livePeers)
    }

    @Test("peers discover each other via the tracker only")
    func trackerOnly() async throws {
        let (tracker, seeder, leecher, item, peers) = try await Self.trackerSwarm(isPrivate: false)
        #expect(peers.contains { $0.source.contains("tracker") })
        #expect(try TestEnv.sha256(seeder.content) == TestEnv.sha256(leecher.downloads.appendingPathComponent("tracked.bin")))
        let trackers = try await leecher.manager.trackers(item.id)
        #expect(trackers.count == 1)
        #expect(trackers.first?.url == tracker.announceURL)
        #expect(trackers.first?.status == .working)
        #expect(trackers.first?.lastAnnounce != nil)
        #expect(tracker.announceCount >= 2)

        // Extra trackers can be added to public torrents (validated, new tier).
        try await leecher.manager.addTrackers(item.id, urls: ["udp://127.0.0.1:9/announce"])
        let all = try await leecher.manager.trackers(item.id)
        #expect(all.count == 2)
        #expect(all.last?.tier == 1)
        await #expect(throws: NexusError.self) {
            try await leecher.manager.addTrackers(item.id, urls: ["javascript:alert(1)"])
        }
        try await leecher.manager.reannounce(item.id)
        await TestEnv.cleanup([leecher, seeder.node])
        tracker.stop()
    }

    @Test("private torrent: no extra trackers, no DHT/PEX peers")
    func privateTorrent() async throws {
        let (tracker, seeder, leecher, item, peers) = try await Self.trackerSwarm(isPrivate: true)
        let current = try #require(await leecher.item(item.id))
        #expect(current.isPrivate)
        #expect(await leecher.manager.metadata(item.id)?.isPrivate == true)
        do {
            try await leecher.manager.addTrackers(item.id, urls: ["http://127.0.0.1:1/announce"])
            Issue.record("addTrackers must be refused for private torrents")
        } catch NexusError.unsupported {
            // expected
        }
        #expect(try await leecher.manager.trackers(item.id).count == 1)
        #expect(!peers.isEmpty)
        for p in peers {
            #expect(!p.source.contains("dht"))
            #expect(!p.source.contains("pex"))
            #expect(!p.source.contains("lsd"))
        }
        #expect(peers.contains { $0.source.contains("tracker") })
        try await leecher.manager.reannounce(item.id)
        await TestEnv.cleanup([leecher, seeder.node])
        tracker.stop()
    }
}
