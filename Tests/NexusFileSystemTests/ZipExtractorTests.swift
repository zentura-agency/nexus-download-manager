import Foundation
import NexusCore
import Testing
@testable import NexusFileSystem

@Suite("ZIP extraction")
struct ZipExtractorTests {
    /// Creates a source tree, zips it with /usr/bin/zip and returns (dir, archive, files).
    func makeSystemZip(_ dir: TempDir, stored: Bool) throws -> (URL, [String: Data]) {
        let files: [String: Data] = [
            "readme.txt": Data("hello zip\n".utf8),
            "nested/dir/deep.bin": randomBytes(300_000, seed: 5),
            "nested/genome.txt": Data(randomBytes(2 << 20, seed: 8).map { Array("ACGT".utf8)[Int($0 & 3)] }), // ≈4:1
            "empty.txt": Data(),
            "bin/tool.sh": Data("#!/bin/sh\necho hi\n".utf8),
        ]
        let src = dir.path("src")
        for (name, data) in files { _ = try dir.write("src/" + name, data) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: src.appendingPathComponent("bin/tool.sh").path)
        try FileManager.default.createDirectory(at: src.appendingPathComponent("emptydir"), withIntermediateDirectories: true)
        let archive = dir.path(stored ? "stored.zip" : "deflate.zip")
        let status = try run("/usr/bin/zip", (stored ? ["-0"] : []) + ["-r", "-q", archive.path, "."], cwd: src)
        #expect(status == 0)
        return (archive, files)
    }

    @Test("Deflate archive from /usr/bin/zip with nested directories", arguments: [false, true])
    func systemZip(stored: Bool) async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let (archive, files) = try makeSystemZip(dir, stored: stored)
        let out = dir.path("out")
        let extracted = try await ZipExtractor().extractZip(archive, to: out)
        #expect(extracted.count == files.count)
        for (name, data) in files {
            #expect(try Data(contentsOf: out.appendingPathComponent(name)) == data, "\(name)")
        }
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("emptydir").path, isDirectory: &isDir) && isDir.boolValue)
        #expect(try posixPermissions(out.appendingPathComponent("bin/tool.sh")) == 0o755)
        #expect(try posixPermissions(out.appendingPathComponent("readme.txt")) == 0o644)
        // Re-extracting over existing files replaces them.
        let again = try await ZipExtractor().extractZip(archive, to: out)
        #expect(again.count == files.count)
    }

    @Test("Hand-built stored, deflate and ZIP64 archives")
    func builtArchives() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        for zip64 in [false, true] {
            var b = ZipBuilder()
            b.zip64 = zip64
            b.add(.init(name: "a/b/c.txt", data: Data("deflated content".utf8)))
            b.add(.init(name: "raw.bin", data: randomBytes(70_000), method: 0))
            b.add(.init(name: "a/", data: Data(), method: 0, unixMode: 0o040755))
            let archive = try dir.write("built\(zip64).zip", b.build())
            let out = dir.path("built-out-\(zip64)")
            let files = try await ZipExtractor().extractZip(archive, to: out)
            #expect(files.map(\.lastPathComponent) == ["c.txt", "raw.bin"])
            #expect(try Data(contentsOf: out.appendingPathComponent("a/b/c.txt")) == Data("deflated content".utf8))
            #expect(try Data(contentsOf: out.appendingPathComponent("raw.bin")) == randomBytes(70_000))
        }
    }

    /// Extracts a malicious archive and checks it is rejected without writing anything.
    func expectRejected(_ builder: ZipBuilder, limits: ZipExtractionLimits = .default,
                        sourceLocation: SourceLocation = #_sourceLocation) async throws -> NexusError? {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let archive = try dir.write("evil.zip", builder.build())
        let out = dir.path("out")
        do {
            _ = try await ZipExtractor(limits: limits).extractZip(archive, to: out)
            Issue.record("malicious archive was extracted", sourceLocation: sourceLocation)
            return nil
        } catch let e as NexusError {
            let leftovers = (try? FileManager.default.subpathsOfDirectory(atPath: out.path)) ?? []
            #expect(leftovers.isEmpty, "files left behind: \(leftovers)", sourceLocation: sourceLocation)
            #expect(!FileManager.default.fileExists(atPath: dir.path("evil.txt").path), sourceLocation: sourceLocation)
            return e
        }
    }

    @Test("Path traversal, absolute, backslash and NUL names are rejected")
    func traversal() async throws {
        for name in ["../evil.txt", "a/../../evil.txt", "/tmp/evil.txt", "..\\..\\evil.txt", "C:/evil.txt", "~/evil.txt"] {
            var b = ZipBuilder()
            b.add(.init(name: "ok.txt", data: Data("fine".utf8)))
            b.add(.init(name: name, data: Data("pwned".utf8)))
            let e = try await expectRejected(b)
            if case .pathTraversal? = e {} else { Issue.record("\(name): expected pathTraversal, got \(String(describing: e))") }
        }
        var nul = ZipBuilder()
        nul.add(.init(name: "a", data: Data("x".utf8), nameBytesOverride: Array("safe.txt".utf8) + [0] + Array("/../../x".utf8)))
        let e = try await expectRejected(nul)
        if case .pathTraversal? = e {} else { Issue.record("NUL: expected pathTraversal, got \(String(describing: e))") }
    }

    @Test("Symlink entries are refused")
    func symlinkEntry() async throws {
        var b = ZipBuilder()
        b.add(.init(name: "link", data: Data("/etc/passwd".utf8), method: 0, unixMode: 0o120777))
        b.add(.init(name: "link/evil.txt", data: Data("x".utf8)))
        let e = try await expectRejected(b)
        if case .unsupported? = e {} else { Issue.record("expected unsupported, got \(String(describing: e))") }
    }

    @Test("Existing symlinks in the destination are never followed")
    func existingSymlink() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let outside = dir.path("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let out = dir.path("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: out.appendingPathComponent("link"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: out.appendingPathComponent("file.txt"),
                                                   withDestinationURL: outside.appendingPathComponent("target.txt"))
        var b = ZipBuilder()
        b.add(.init(name: "link/evil.txt", data: Data("x".utf8)))
        let archive = try dir.write("a.zip", b.build())
        await #expect(throws: NexusError.self) { _ = try await ZipExtractor().extractZip(archive, to: out) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)

        // A symlink at a file's own path is replaced by a regular file, never written through.
        var b2 = ZipBuilder()
        b2.add(.init(name: "file.txt", data: Data("inside".utf8)))
        let archive2 = try dir.write("b.zip", b2.build())
        _ = try await ZipExtractor().extractZip(archive2, to: out)
        #expect(!PathSafety.isSymlink(out.appendingPathComponent("file.txt")))
        #expect(try Data(contentsOf: out.appendingPathComponent("file.txt")) == Data("inside".utf8))
        #expect(!FileManager.default.fileExists(atPath: outside.appendingPathComponent("target.txt").path))
    }

    @Test("CRC mismatch is detected and partial output removed")
    func crcMismatch() async throws {
        var b = ZipBuilder()
        b.add(.init(name: "good.txt", data: Data("good".utf8)))
        b.add(.init(name: "bad.bin", data: randomBytes(10_000), crcOverride: 0xDEAD_BEEF))
        let e = try await expectRejected(b)
        if case .checksumMismatch? = e {} else { Issue.record("expected checksumMismatch, got \(String(describing: e))") }
    }

    @Test("Compression-ratio bombs and lying sizes are rejected")
    func bombs() async throws {
        // Declared 100 MB from a few bytes of input: ratio far above 1000:1.
        var declared = ZipBuilder()
        declared.add(.init(name: "bomb.bin", data: Data(count: 1000), uncompressedSizeOverride: 100_000_000))
        let e1 = try await expectRejected(declared)
        if case .unsupported? = e1 {} else { Issue.record("expected unsupported, got \(String(describing: e1))") }

        // Real 30 MiB of zeros compresses beyond 1000:1.
        var real = ZipBuilder()
        real.add(.init(name: "zeros.bin", data: Data(count: 30 << 20)))
        let e2 = try await expectRejected(real)
        if case .unsupported? = e2 {} else { Issue.record("expected unsupported, got \(String(describing: e2))") }

        // Header claims 1000 bytes but the stream inflates to 1 MiB: stopped at the declared size.
        var lying = ZipBuilder()
        lying.add(.init(name: "liar.bin", data: randomBytes(1 << 20), uncompressedSizeOverride: 1000))
        let e3 = try await expectRejected(lying)
        #expect(e3 != nil)

        // Total size and entry count limits.
        var many = ZipBuilder()
        for i in 0..<5 { many.add(.init(name: "f\(i).txt", data: randomBytes(1000, seed: UInt64(i)))) }
        _ = try await expectRejected(many, limits: ZipExtractionLimits(maxEntries: 4))
        _ = try await expectRejected(many, limits: ZipExtractionLimits(maxTotalUncompressedBytes: 4000))
    }

    @Test("Encrypted entries and unknown methods are refused")
    func encrypted() async throws {
        var b = ZipBuilder()
        b.add(.init(name: "secret.txt", data: Data("x".utf8), method: 0, flags: 0x0001))
        let e = try await expectRejected(b)
        if case .unsupported? = e {} else { Issue.record("expected unsupported, got \(String(describing: e))") }
        var m = ZipBuilder()
        m.add(.init(name: "bz.txt", data: Data("x".utf8), method: 12))
        _ = try await expectRejected(m)
    }

    @Test("Garbage and truncated archives fail cleanly")
    func garbage() async throws {
        let dir = try TempDir()
        defer { dir.cleanup() }
        let junk = try dir.write("junk.zip", randomBytes(5000))
        await #expect(throws: NexusError.self) { _ = try await ZipExtractor().extractZip(junk, to: dir.path("o1")) }
        var b = ZipBuilder()
        b.add(.init(name: "x.bin", data: randomBytes(50_000)))
        let full = b.build()
        let truncated = try dir.write("trunc.zip", full.prefix(full.count / 2) + full.suffix(22))
        await #expect(throws: NexusError.self) { _ = try await ZipExtractor().extractZip(truncated, to: dir.path("o2")) }
    }

    @Test("CRC-32 known values")
    func crcValues() {
        #expect(CRC32.checksum(Data()) == 0)
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(CRC32.checksum(Data("The quick brown fox jumps over the lazy dog".utf8)) == 0x414F_A339)
        var incremental = CRC32()
        let data = randomBytes(100_003)
        incremental.update(data.prefix(77))
        incremental.update(data.dropFirst(77))
        #expect(incremental.value == CRC32.checksum(data))
    }
}
