import Foundation
import NexusCore
import Testing
@testable import NexusTorrent

@Suite("Magnet metadata retrieval")
struct MagnetMetadataTests {
    @Test("select files after metadata: nothing downloads until chosen, then only that file")
    func selectAfterMetadata() async throws {
        let layout: [(path: String, size: Int)] = [
            ("one.bin", 1_200_000), ("two.bin", 900_000), ("three.bin", 1_000_000),
        ]
        let seeder = try await TestEnv.makeSeeder(files: layout, singleFile: false,
                                                  options: .init(pieceSize: 32 * 1024, mode: .hybrid))
        let leecher = try await TestEnv.makeNode()
        let v1 = try #require(seeder.item.infoHashV1)
        let seederPort = await seeder.node.port()
        let probe = EventProbe(leecher.manager.events()) {
            if case .metadataReceived = $0 { return true } else { return false }
        }
        let magnet = "magnet:?xt=urn:btih:\(v1)&dn=payload"
        let item = try await leecher.manager.add(AddTorrentRequest(source: .magnet(magnet), savePath: leecher.downloads.path,
                                                                  selectFilesAfterMetadata: true))
        #expect(item.hasMetadata == false)
        #expect(item.magnetURI == magnet)
        try await leecher.manager.connectPeer(item.id, host: "127.0.0.1", port: seederPort)

        let event = await probe.value(timeout: 30)
        guard case .metadataReceived(let eventID, let info)? = event else {
            Issue.record("no metadataReceived event")
            await TestEnv.cleanup([leecher, seeder.node])
            return
        }
        #expect(eventID == item.id)
        #expect(info.name == "payload")
        let realFiles = info.files.filter { !$0.isPadFile }
        // libtorrent orders v2/hybrid files canonically (sorted by path).
        let expected = layout.map { ("payload/\($0.path)", Int64($0.size)) }.sorted { $0.0 < $1.0 }
        #expect(realFiles.map(\.path) == expected.map(\.0))
        #expect(realFiles.map(\.size) == expected.map(\.1))
        #expect(info.infoHashV1 == v1)

        // Metadata is persisted: item updated, .torrent written.
        let updated = await TestEnv.waitUntil(timeout: 5) { await leecher.item(item.id)?.hasMetadata == true }
        #expect(updated)
        let torrentFile = leecher.paths.torrentsDirectory.appendingPathComponent("\(v1).torrent")
        #expect(FileManager.default.fileExists(atPath: torrentFile.path))
        #expect(try await leecher.repository.fetchFiles(for: item.id).filter { !$0.isPadFile }.count == layout.count)

        // No file data while every file has priority 0.
        try await Task.sleep(for: .seconds(1.5))
        let before = try await leecher.manager.files(item.id).filter { !$0.isPadFile }
        #expect(before.allSatisfy { $0.priority == .skip })
        #expect(before.allSatisfy { $0.downloadedBytes == 0 })
        #expect(await leecher.item(item.id)?.totalWantedDone == 0)

        // Select only the second file.
        let target = try #require(before.first { $0.path == "payload/two.bin" })
        try await leecher.manager.setFilePriorities(item.id, priorities: [target.index: .normal])
        try await leecher.manager.connectPeer(item.id, host: "127.0.0.1", port: seederPort)
        let done = await TestEnv.waitUntil(timeout: 45) {
            guard let files = try? await leecher.manager.files(item.id),
                  let f = files.first(where: { $0.index == target.index }) else { return false }
            return f.downloadedBytes == f.size
        }
        #expect(done, "selected file did not complete")
        let finished = await TestEnv.waitUntil(timeout: 10) { await leecher.item(item.id)?.state.isComplete == true }
        #expect(finished)

        let a = try TestEnv.sha256(seeder.content.appendingPathComponent("two.bin"))
        let b = try TestEnv.sha256(leecher.downloads.appendingPathComponent("payload/two.bin"))
        #expect(a == b)
        let after = try await leecher.manager.files(item.id).filter { !$0.isPadFile && $0.index != target.index }
        #expect(after.allSatisfy { $0.downloadedBytes < $0.size })
        for other in ["one.bin", "three.bin"] {
            let url = leecher.downloads.appendingPathComponent("payload/\(other)")
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int64 {
                // A sparse placeholder may exist, but it must not contain the full file.
                let full = (try? TestEnv.sha256(url)) == (try? TestEnv.sha256(seeder.content.appendingPathComponent(other)))
                #expect(!full || size == 0)
            }
        }
        #expect(await leecher.manager.metadata(item.id)?.name == "payload")
        await TestEnv.cleanup([leecher, seeder.node])
    }

    @Test("x.pe peers in a magnet are contacted automatically")
    func magnetWithPeer() async throws {
        let seeder = try await TestEnv.makeSeeder(files: [("solo.bin", 600_000)], singleFile: true)
        let leecher = try await TestEnv.makeNode()
        let v1 = try #require(seeder.item.infoHashV1)
        let magnet = "magnet:?xt=urn:btih:\(v1)&x.pe=127.0.0.1:\(await seeder.node.port())"
        let item = try await leecher.manager.add(AddTorrentRequest(source: .magnet(magnet), savePath: leecher.downloads.path))
        let done = await TestEnv.waitUntil(timeout: 45) { await leecher.item(item.id)?.state.isComplete == true }
        #expect(done)
        #expect(try TestEnv.sha256(seeder.content) == TestEnv.sha256(leecher.downloads.appendingPathComponent("solo.bin")))
        await TestEnv.cleanup([leecher, seeder.node])
    }
}
