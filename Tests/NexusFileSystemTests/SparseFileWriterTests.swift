import Foundation
import NexusCore
import Testing
@testable import NexusFileSystem

@Suite("Sparse file writer")
struct SparseFileWriterTests {
    @Test("Concurrent pwrites of disjoint ranges produce exact bytes")
    func concurrentDisjointWrites() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let size = 8 << 20
        let chunk = 256 << 10
        let payload = randomBytes(size, seed: 99)
        let url = TemporaryFileManager.partialURL(for: dir.path("movie.mkv"))
        #expect(url.lastPathComponent == "movie.mkv.nexuspart")
        let writer = try SparseFileWriter(url: url, preallocateSize: Int64(size))
        #expect(try await writer.currentSize() == Int64(size))

        // Writes arrive in a scrambled order from 32 concurrent tasks.
        let offsets = Array(stride(from: 0, to: size, by: chunk)).shuffled()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for offset in offsets {
                let piece = payload.subdata(in: offset..<(offset + chunk))
                group.addTask { try await writer.write(piece, at: Int64(offset)) }
            }
            try await group.waitForAll()
        }
        try await writer.synchronize(full: true)
        #expect(await writer.bytesWritten == Int64(size))
        try await writer.close()
        #expect(try Data(contentsOf: url) == payload)
        let mode = try posixPermissions(url)
        #expect(mode & 0o777 == 0o644 & ~Int(umaskValue()))
    }

    @Test("Reopening keeps existing bytes (resume); truncate and errors")
    func resumeAndTruncate() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let url = dir.path("f.nexuspart")
        let first = try SparseFileWriter(url: url)
        try await first.write(Data("hello".utf8), at: 0)
        try await first.close()
        try await first.close() // idempotent
        await #expect(throws: NexusError.self) { try await first.write(Data("x".utf8), at: 0) }

        let second = try SparseFileWriter(url: url)
        try await second.write(Data(" world".utf8), at: 5)
        #expect(try await second.currentSize() == 11)
        try await second.truncate(to: 5)
        #expect(try await second.currentSize() == 5)
        await #expect(throws: NexusError.self) { try await second.write(Data("x".utf8), at: -1) }
        try await second.close()
        #expect(try Data(contentsOf: url) == Data("hello".utf8))

        let fresh = try SparseFileWriter(url: url, truncate: true)
        #expect(try await fresh.currentSize() == 0)
        try await fresh.close()
    }

    @Test("A symlink planted at the partial path is refused")
    func symlinkRefused() throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let target = dir.path("victim.txt")
        try Data("keep".utf8).write(to: target)
        let link = dir.path("download.nexuspart")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: NexusError.self) { _ = try SparseFileWriter(url: link, truncate: true) }
        #expect(try Data(contentsOf: target) == Data("keep".utf8))
    }
}

func umaskValue() -> mode_t {
    let current = umask(0)
    umask(current)
    return current
}
