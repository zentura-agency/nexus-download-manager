import Foundation
import Testing
import NexusCore
@testable import NexusPersistence

@Suite("GRDBTorrentRepository")
struct TorrentRepositoryTests {
    let db: DatabaseManager
    let repo: GRDBTorrentRepository

    init() throws {
        db = try DatabaseManager.inMemory()
        repo = GRDBTorrentRepository(database: db)
    }

    @Test("Round-trips torrents with every SeedingPolicy case", arguments: [
        SeedingPolicy.useGlobal, .unlimited, .noSeeding,
        .custom(ratio: 1.5, minutes: 120), .custom(ratio: nil, minutes: 30),
        .custom(ratio: 0.25, minutes: nil), .custom(ratio: nil, minutes: nil),
    ])
    func roundTripSeedingPolicies(policy: SeedingPolicy) async throws {
        let item = Fixtures.fullTorrent(seeding: policy)
        try await repo.insert(item)
        let fetched = try #require(try await repo.fetch(id: item.id))
        #expect(fetched == item)
        #expect(fetched.seedingPolicy == policy)
    }

    @Test("Round-trips a minimal torrent and looks up by info-hash case-insensitively")
    func minimalAndInfoHash() async throws {
        let item = Fixtures.minimalTorrent()
        try await repo.insert(item)
        #expect(try await repo.fetch(id: item.id) == item)
        #expect(try await repo.fetch(infoHash: item.infoHash.uppercased())?.id == item.id)
        #expect(try await repo.fetch(infoHash: Fixtures.hexHash(999)) == nil)
    }

    @Test("Duplicate info_hash is rejected (repository and schema)")
    func duplicateInfoHash() async throws {
        let first = Fixtures.minimalTorrent(seed: 7)
        try await repo.insert(first)
        var second = Fixtures.minimalTorrent(seed: 7)
        second.infoHash = first.infoHash.uppercased()
        await #expect(throws: NexusError.duplicate("torrent with info-hash \(second.infoHash)")) {
            try await repo.insert(second)
        }
        // The UNIQUE index is the backstop even when bypassing the repository.
        #expect(throws: (any Error).self) {
            try db.writer.write { conn in
                try TorrentRecord(second).insert(conn)
            }
        }
        // Updating another torrent to an existing hash is refused too.
        var other = Fixtures.minimalTorrent(seed: 8)
        try await repo.insert(other)
        other.infoHash = first.infoHash
        await #expect(throws: NexusError.self) { try await repo.update(other) }
    }

    @Test("Invalid info-hash and non-finite progress are rejected")
    func validation() async throws {
        var bad = Fixtures.minimalTorrent()
        bad.infoHash = "not-hex!"
        await #expect(throws: NexusError.self) { try await repo.insert(bad) }
        var nan = Fixtures.minimalTorrent(seed: 3)
        nan.progress = .nan
        await #expect(throws: NexusError.self) { try await repo.insert(nan) }
        await #expect(throws: NexusError.self) {
            try await repo.insert(Fixtures.fullTorrent(seeding: .custom(ratio: .infinity, minutes: nil)))
        }
    }

    @Test("Files, trackers and peers round-trip and cascade on delete")
    func children() async throws {
        let t = Fixtures.fullTorrent()
        try await repo.insert(t)
        let files = [
            TorrentFileEntry(index: 1, path: "dir/b.bin", size: 20, priority: .skip, downloadedBytes: 0, isPadFile: true),
            TorrentFileEntry(index: 0, path: "dir/a.bin", size: 10, priority: .high, downloadedBytes: 10, isSymlink: true),
            TorrentFileEntry(index: 2, path: "c.txt", size: 5, priority: .low),
        ]
        try await repo.replaceFiles(files, for: t.id)
        #expect(try await repo.fetchFiles(for: t.id) == files.sorted { $0.index < $1.index })

        let trackers = [
            TorrentTrackerInfo(url: "udp://tracker.example.test:80/announce", tier: 0, status: .working, message: "ok",
                               seeds: 10, peers: 20, downloaded: 30, nextAnnounce: Date(), lastAnnounce: Date().addingTimeInterval(-60)),
            TorrentTrackerInfo(url: "https://backup.example.test/announce", tier: 1),
        ]
        try await repo.replaceTrackers(trackers, for: t.id)
        #expect(try await repo.fetchTrackers(for: t.id) == trackers)

        let now = Date()
        let peers = [
            StoredPeer(ip: "10.0.0.1", port: 6881, client: "qBittorrent", lastSeenAt: now),
            StoredPeer(ip: "10.0.0.2", port: 51413, client: nil, lastSeenAt: now.addingTimeInterval(-10)),
            StoredPeer(ip: "10.0.0.1", port: 6881, client: "Transmission", lastSeenAt: now.addingTimeInterval(5)),
        ]
        try await repo.replacePeers(peers, for: t.id)
        let storedPeers = try await repo.fetchPeers(for: t.id)
        #expect(storedPeers.count == 2)
        #expect(storedPeers.first == peers[2])

        let map = TorrentPieceMap(pieceCount: 20, have: Data([0b1010_0000, 0xFF, 0x0F]), downloading: [1, 3], availability: Array(0..<20))
        try await repo.savePieceMap(map, for: t.id)
        try await repo.saveBlobReference(TorrentBlobReference(torrentID: t.id, metadataPath: "/tmp/x.torrent",
                                                              resumeDataPath: "/tmp/x.resume", resumeDataSize: 10))

        try await repo.delete(id: t.id)
        #expect(try await repo.fetchFiles(for: t.id).isEmpty)
        #expect(try await repo.fetchTrackers(for: t.id).isEmpty)
        #expect(try await repo.fetchPeers(for: t.id).isEmpty)
        #expect(try await repo.fetchPieceMap(for: t.id) == nil)
        #expect(try await repo.fetchBlobReference(for: t.id) == nil)
    }

    @Test("Piece map round-trips (BLOB bitfield + JSON arrays) and is replaced on save")
    func pieceMap() async throws {
        let t = Fixtures.minimalTorrent()
        try await repo.insert(t)
        #expect(try await repo.fetchPieceMap(for: t.id) == nil)
        let map = TorrentPieceMap(pieceCount: 12, have: Data([0xF0, 0x80]), downloading: [5, 6], availability: [1, 2, 3])
        try await repo.savePieceMap(map, for: t.id)
        let fetched = try #require(try await repo.fetchPieceMap(for: t.id))
        #expect(fetched == map)
        #expect(fetched.completedCount == 5)
        let empty = TorrentPieceMap(pieceCount: 12, have: Data([0xFF, 0xF0]))
        try await repo.savePieceMap(empty, for: t.id)
        #expect(try await repo.fetchPieceMap(for: t.id) == empty)
        await #expect(throws: NexusError.self) { try await repo.savePieceMap(map, for: UUID()) }
    }

    @Test("Blob references store paths only and enforce the blob directory")
    func blobReferences() async throws {
        let dir = try TempDirectory()
        let guarded = GRDBTorrentRepository(database: db, blobDirectory: dir.url)
        let t = Fixtures.minimalTorrent()
        try await guarded.insert(t)
        let ref = TorrentBlobReference(torrentID: t.id, metadataPath: dir.file("a.torrent").path,
                                       resumeDataPath: dir.file("a.fastresume").path, resumeDataSize: 4096)
        try await guarded.saveBlobReference(ref)
        #expect(try await guarded.fetchBlobReference(for: t.id) == ref)
        var updated = ref
        updated.metadataPath = nil
        updated.resumeDataSize = 8192
        try await guarded.saveBlobReference(updated)
        #expect(try await guarded.fetchBlobReference(for: t.id) == updated)
        await #expect(throws: NexusError.self) {
            try await guarded.saveBlobReference(TorrentBlobReference(torrentID: t.id, metadataPath: "/etc/passwd",
                                                                     resumeDataPath: nil, resumeDataSize: 0))
        }
        await #expect(throws: NexusError.self) {
            try await guarded.saveBlobReference(TorrentBlobReference(torrentID: t.id, metadataPath: "relative/path",
                                                                     resumeDataPath: nil, resumeDataSize: 0))
        }
    }

    @Test("saveStats updates many torrents in one call and skips unknown ids")
    func saveStats() async throws {
        var a = Fixtures.minimalTorrent(seed: 10)
        var b = Fixtures.minimalTorrent(seed: 11)
        try await repo.insert(a)
        try await repo.insert(b)
        a.state = .downloading
        a.progress = 0.5
        a.downloadedBytes = 500
        a.totalWantedDone = 400
        b.state = .seeding
        b.progress = 1
        b.uploadedBytes = 9_999
        b.completedAt = Date()
        b.seedingSeconds = 77
        let ghost = Fixtures.minimalTorrent(seed: 12)
        try await repo.saveStats([a, b, ghost])
        #expect(try await repo.fetch(id: a.id) == a)
        #expect(try await repo.fetch(id: b.id) == b)
        #expect(try await repo.fetch(id: ghost.id) == nil)
        #expect(try await repo.fetchAll().count == 2)
    }

    @Test("Child writes for a missing torrent are notFound")
    func missingTorrent() async throws {
        let id = UUID()
        await #expect(throws: NexusError.notFound("torrent \(id.uuidString)")) { try await repo.replaceFiles([], for: id) }
        await #expect(throws: NexusError.self) { try await repo.update(Fixtures.minimalTorrent(seed: 55)) }
    }
}
