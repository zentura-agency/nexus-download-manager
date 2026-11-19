import CryptoKit
import Foundation
import NexusCore
import os
import Testing
@testable import NexusFileSystem

@Suite("Hashing and integrity")
struct HashingTests {
    let hasher = HashingService()

    @Test("SHA-256 known vectors", arguments: [
        ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
         "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
    ])
    func vectors(input: String, expected: String) async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let url = try dir.write("v.txt", Data(input.utf8))
        #expect(try await hasher.sha256(of: url, progress: nil) == expected)
        #expect(HashingService.sha256Hex(Data(input.utf8)) == expected)
    }

    @Test("One million 'a' and multi-chunk files with progress")
    func largeFiles() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let million = try dir.write("a.txt", Data(repeating: UInt8(ascii: "a"), count: 1_000_000))
        #expect(try await hasher.sha256(of: million, progress: nil)
                == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")

        let data = randomBytes(3 * HashingService.chunkSize + 12345, seed: 77)
        let url = try dir.write("big.bin", data)
        let last = OSAllocatedUnfairLock(initialState: Int64(0))
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let hex = try await hasher.sha256(of: url) { n in
            last.withLock { $0 = n }
            calls.withLock { $0 += 1 }
        }
        let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(hex == expected)
        #expect(last.withLock { $0 } == Int64(data.count))
        #expect(calls.withLock { $0 } == 4)
    }

    @Test("Hashing is cancellable")
    func cancellation() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let url = dir.path("sparse.bin")
        #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 4 << 30) // 4 GiB sparse file (no disk usage)
        try handle.close()
        let task = Task { try await hasher.sha256(of: url, progress: nil) }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test("Integrity verification")
    func integrity() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let url = try dir.write("f.bin", Data("abc".utf8))
        let service = FileIntegrityService()
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(try await service.verify(fileAt: url, expectedSHA256: abc.uppercased(), expectedSize: 3) == abc)
        #expect(try await service.verify(fileAt: url, expectedSHA256: "  sha256:\(abc)\n", expectedSize: nil) == abc)
        #expect(try await service.verify(fileAt: url, expectedSHA256: nil, expectedSize: nil) == abc)
        let wrong = String(repeating: "0", count: 64)
        await #expect(throws: NexusError.checksumMismatch(expected: wrong, actual: abc)) {
            try await service.verify(fileAt: url, expectedSHA256: wrong, expectedSize: nil)
        }
        await #expect(throws: NexusError.sizeMismatch(expected: 4, actual: 3)) {
            try await service.verify(fileAt: url, expectedSHA256: abc, expectedSize: 4)
        }
        await #expect(throws: NexusError.self) {
            try await service.verify(fileAt: url, expectedSHA256: "xyz", expectedSize: nil)
        }
        #expect(FileIntegrityService.normalizedSHA256("ABC") == nil)
    }
}
