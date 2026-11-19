import Foundation
import NexusCore
import Testing
@testable import NexusTorrent

@Suite("Local swarm (loopback)")
struct LocalSwarmTests {
    /// Adds the seeder's torrent to `leecher`, connects to the seeder and waits for completion.
    static func download(_ seeder: Seeder, into leecher: TestNode,
                         request: AddTorrentRequest? = nil, timeout: TimeInterval = 60) async throws -> TorrentItem {
        let req = request ?? AddTorrentRequest(source: .torrentFile(seeder.torrent), savePath: leecher.downloads.path)
        let item = try await leecher.manager.add(req)
        try await leecher.manager.connectPeer(item.id, host: "127.0.0.1", port: await seeder.node.port())
        let done = await TestEnv.waitUntil(timeout: timeout) {
            guard let i = await leecher.item(item.id) else { return false }
            return i.state.isComplete && i.progress >= 1
        }
        #expect(done, "leecher did not complete")
        return await leecher.item(item.id) ?? item
    }

    @Test("single-file torrent transfers byte-identical")
    func singleFile() async throws {
        let seeder = try await TestEnv.makeSeeder(files: [("movie.bin", 5 * 1024 * 1024 + 123)], singleFile: true)
        let leecher = try await TestEnv.makeNode()
        let finished = EventProbe(leecher.manager.events()) { if case .finished = $0 { return true } else { return false } }
        let item = try await Self.download(seeder, into: leecher)
        #expect(await finished.value(timeout: 10) != nil)

        let original = try TestEnv.sha256(seeder.content)
        let copy = try TestEnv.sha256(leecher.downloads.appendingPathComponent("movie.bin"))
        #expect(original == copy)
        #expect(item.hasMetadata)
        #expect(item.completedAt != nil)
        #expect(await leecher.history.entries.contains { $0.kind == .completed && $0.torrentID == item.id })
        // Seeder reports upload, leecher's files are complete.
        let uploaded = await TestEnv.waitUntil(timeout: 5) {
            (await seeder.node.item(seeder.item.id)?.uploadedBytes ?? 0) > 0
        }
        #expect(uploaded)
        let files = try await leecher.manager.files(item.id)
        #expect(files.count == 1)
        #expect(files[0].downloadedBytes == files[0].size)
        let pieces = try await leecher.manager.pieces(item.id)
        #expect(pieces.pieceCount > 0)
        #expect(pieces.completedCount == pieces.pieceCount)
        await TestEnv.cleanup([leecher, seeder.node])
    }

    @Test("multi-file torrent transfers byte-identical")
    func multiFile() async throws {
        let layout: [(path: String, size: Int)] = [
            ("a/first.bin", 2 * 1024 * 1024 + 7), ("b/second.dat", 1_500_000), ("third.txt", 700_001),
        ]
        let seeder = try await TestEnv.makeSeeder(files: layout, singleFile: false)
        let leecher = try await TestEnv.makeNode()
        let item = try await Self.download(seeder, into: leecher)
        for f in layout {
            let a = try TestEnv.sha256(seeder.content.appendingPathComponent(f.path))
            let b = try TestEnv.sha256(leecher.downloads.appendingPathComponent("payload").appendingPathComponent(f.path))
            #expect(a == b, "\(f.path) differs")
        }
        let files = try await leecher.manager.files(item.id).filter { !$0.isPadFile }
        #expect(files.count == layout.count)
        #expect(files.allSatisfy { $0.downloadedBytes == $0.size })
        let peers = try await seeder.node.manager.peers(seeder.item.id)
        #expect(peers.allSatisfy { $0.ip == "127.0.0.1" })
        await TestEnv.cleanup([leecher, seeder.node])
    }

    @Test("recheck detects a corrupted piece")
    func corruptedPiece() async throws {
        let seeder = try await TestEnv.makeSeeder(files: [("data.bin", 1024 * 1024)], singleFile: true,
                                                  options: .init(pieceSize: 64 * 1024, mode: .v1Only))
        // Flip one byte in the middle of the payload.
        let handle = try FileHandle(forUpdating: seeder.content)
        try handle.seek(toOffset: 300_000)
        let original = try handle.read(upToCount: 1) ?? Data([0])
        try handle.seek(toOffset: 300_000)
        try handle.write(contentsOf: Data([original[original.startIndex] ^ 0xff]))
        try handle.close()

        try await seeder.node.manager.recheck(seeder.item.id)
        let degraded = await TestEnv.waitUntil(timeout: 30) {
            guard let i = await seeder.node.item(seeder.item.id) else { return false }
            return i.progress < 1 && i.state == .downloading
        }
        #expect(degraded, "recheck should find the corrupted piece")
        let pieces = try await seeder.node.manager.pieces(seeder.item.id)
        #expect(pieces.completedCount == pieces.pieceCount - 1, "have \(pieces.completedCount)/\(pieces.pieceCount)")
        #expect(!pieces.hasPiece(300_000 / (64 * 1024)))
        await TestEnv.cleanup([seeder.node])
    }

    @Test("duplicate add is rejected and remove(deleteFiles:) deletes data")
    func duplicateAndRemove() async throws {
        let seeder = try await TestEnv.makeSeeder(files: [("dup.bin", 512 * 1024)], singleFile: true)
        let leecher = try await TestEnv.makeNode()
        let item = try await Self.download(seeder, into: leecher)

        do {
            _ = try await leecher.manager.add(AddTorrentRequest(source: .torrentFile(seeder.torrent)))
            Issue.record("duplicate add should throw")
        } catch NexusError.duplicate {
            // expected
        }
        let v1 = try #require(seeder.item.infoHashV1)
        do {
            _ = try await leecher.manager.add(AddTorrentRequest(source: .magnet("magnet:?xt=urn:btih:\(v1)")))
            Issue.record("duplicate magnet should throw")
        } catch NexusError.duplicate {
            // expected
        }
        #expect(await leecher.manager.allTorrents().count == 1)

        let file = leecher.downloads.appendingPathComponent("dup.bin")
        #expect(FileManager.default.fileExists(atPath: file.path))
        let resumeFile = leecher.paths.torrentsDirectory.appendingPathComponent("\(item.infoHash).resume")
        _ = await TestEnv.waitUntil(timeout: 5) { FileManager.default.fileExists(atPath: resumeFile.path) }
        try await leecher.manager.remove(item.id, deleteFiles: true)
        let gone = await TestEnv.waitUntil(timeout: 15) { !FileManager.default.fileExists(atPath: file.path) }
        #expect(gone, "data file should be deleted")
        #expect(await leecher.manager.torrent(item.id) == nil)
        #expect(try await leecher.repository.fetch(id: item.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: resumeFile.path))
        #expect(await leecher.history.entries.contains { $0.kind == .removed })
        await TestEnv.cleanup([leecher, seeder.node])
    }
}
