import Testing
import Foundation
import NexusCore
import NexusTestSupport
import NexusFileSystem
@testable import NexusDownloadEngine

@Suite("HTTP transfers over loopback", .serialized)
struct HTTPTransferTests {
    private func start(_ configure: @Sendable (inout AppSettings) -> Void = { _ in }) async throws -> (LocalHTTPServer, EngineHarness, DownloadManager) {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server, configure: configure)
        let m = h.makeManager()
        try await m.start()
        return (server, h, m)
    }

    @Test("Single connection when the server has no range support")
    func singleConnection() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 5 << 20, seed: 1)
        server.register(path: "/single.bin", data: data, options: .init(supportsRanges: false))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/single.bin")))
        #expect(item.supportsRanges == false)
        let done = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
        #expect(done.actualSHA256 == EngineHarness.sha256(data))
        let gets = server.requests(for: "/single.bin").filter { $0.method == "GET" }
        #expect(gets.allSatisfy { $0.range == nil || $0.range == "bytes=0-0" })
        #expect(!FileManager.default.fileExists(atPath: done.destinationURL.path + ".nexuspart"))
        let quarantine = try #require(QuarantineMarker.value(of: done.destinationURL), "completed downloads must be quarantined")
        #expect(quarantine.hasPrefix("0081;"))
        #expect(quarantine.contains("Nexus Download Manager"))
    }

    @Test("Eight connections download one file in parallel ranges")
    func multiConnection() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 32 << 20, seed: 2)
        server.register(path: "/multi.bin", data: data, options: .init(etag: "\"v1\""))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/multi.bin"), maxConnections: 8))
        #expect(item.supportsRanges == true)
        #expect(item.totalBytes == Int64(data.count))
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 60)
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
        let ranges = Set(server.requests(for: "/multi.bin").compactMap(\.range).filter { $0 != "bytes=0-0" })
        #expect(ranges.count >= 2, "ranges seen: \(ranges)")
        #expect(server.requests(for: "/multi.bin").filter { $0.range != nil && $0.range != "bytes=0-0" }.allSatisfy { $0.ifRange == "\"v1\"" })
    }

    @Test("Falls back to one connection when the server ignores Range")
    func rangeIgnored() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 4 << 20, seed: 3)
        // Advertises ranges (Accept-Ranges) but answers every request with 200 + full body.
        server.register(path: "/ignore.bin", data: data, options: .init(etag: "\"x\"", ignoreRange: true))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/ignore.bin"), maxConnections: 8))
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 60)
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(done.supportsRanges == false)
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
    }

    @Test("Interrupted connections resume from the right offsets")
    func interrupted() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 6 << 20, seed: 4)
        server.register(path: "/flaky.bin", data: data,
                        options: .init(etag: "\"f\"", failAfterBytes: 300_000, failureCount: 4))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/flaky.bin"), maxConnections: 4))
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 60)
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
        // Retried requests must start where the dropped ones stopped, not at the segment start.
        let starts = server.requests(for: "/flaky.bin").compactMap(\.range)
            .compactMap { $0.split(separator: "=").last?.split(separator: "-").first.flatMap { Int64($0) } }
        #expect(starts.contains { $0 > 0 && $0 % (Int64(data.count) / 4) != 0 }, "no mid-segment resume in \(starts)")
    }

    @Test("Pause then resume continues from persisted segments")
    func pauseResume() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 8 << 20, seed: 5)
        server.register(path: "/slow.bin", data: data, options: .init(etag: "\"s\"", bytesPerSecond: 1 << 20))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/slow.bin"), maxConnections: 4))
        try await waitUntil("some progress") { (await m.download(item.id)?.downloadedBytes ?? 0) > 500_000 }
        try await m.pause(item.id)
        let paused = try #require(await m.download(item.id))
        #expect(paused.status == .paused)
        let segments = try await h.repository.fetchSegments(for: item.id)
        #expect(SegmentPlanner.downloadedBytes(segments) > 0)
        let resumeOffsets = Set(segments.filter { !$0.isComplete && $0.downloaded > 0 }.map(\.nextOffset))
        server.clearLog()
        try await m.resume(item.id)
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 60)
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
        let afterStarts = Set(server.requests(for: "/slow.bin").compactMap(\.range)
            .compactMap { $0.split(separator: "=").last?.split(separator: "-").first.flatMap { Int64($0) } })
        #expect(!resumeOffsets.isEmpty)
        #expect(resumeOffsets.isSubset(of: afterStarts), "resume offsets \(resumeOffsets) not requested in \(afterStarts)")
    }

    @Test("A restarted engine resumes and completes the download")
    func restartRecovery() async throws {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 8 << 20, seed: 6)
        server.register(path: "/restart.bin", data: data, options: .init(etag: "\"r\"", bytesPerSecond: 1 << 20))
        let first = h.makeManager()
        try await first.start()
        let item = try await first.add(NewDownloadRequest(url: server.url(for: "/restart.bin"), maxConnections: 4))
        try await waitUntil("progress before restart") { (await first.download(item.id)?.downloadedBytes ?? 0) > 1_000_000 }
        await first.shutdown()
        let persisted = try #require(try await h.repository.fetch(id: item.id))
        #expect(persisted.status == .queued, "auto-resume stores interrupted downloads as queued")
        let before = SegmentPlanner.downloadedBytes(try await h.repository.fetchSegments(for: item.id))
        #expect(before > 0)
        server.clearLog()

        let second = h.makeManager()
        try await second.start()
        let done = try await waitForStatus(second, item.id, [.completed, .failed], timeout: 60)
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
        // After the restart the engine must not fetch the bytes it already had.
        let requested = server.requests(for: "/restart.bin").compactMap(\.range).compactMap { r -> Int64? in
            let parts = r.split(separator: "=").last?.split(separator: "-") ?? []
            guard parts.count == 2, let a = Int64(parts[0]), let b = Int64(parts[1]) else { return nil }
            return b - a + 1
        }.reduce(0, +)
        #expect(requested < Int64(data.count), "requested \(requested) bytes after restart")
        await second.shutdown()
    }

    @Test("A server-side change between pause and resume never yields a corrupt file")
    func resourceChanged() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let v1 = DeterministicData.bytes(count: 4 << 20, seed: 7)
        let v2 = DeterministicData.bytes(count: 4 << 20, seed: 8)
        server.register(path: "/change.bin", data: v1, options: .init(etag: "\"v1\"", bytesPerSecond: 1 << 20))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/change.bin"), maxConnections: 4))
        try await waitUntil("progress") { (await m.download(item.id)?.downloadedBytes ?? 0) > 400_000 }
        try await m.pause(item.id)
        server.replaceResource(path: "/change.bin", data: v2, etag: "\"v2\"")
        try await m.resume(item.id)
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 60)
        if done.status == .completed {
            #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(v2))
        } else {
            #expect(done.errorMessage?.contains("changed") == true)
        }
    }

    @Test("Invalid URLs are rejected before anything is stored", arguments: [
        "file:///etc/passwd", "javascript:alert(1)", "https://", "data:text/plain,x",
    ])
    func invalidURLs(_ raw: String) async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let url = URL(string: raw) ?? URL(fileURLWithPath: "/")
        await #expect(throws: NexusError.self) { _ = try await m.add(NewDownloadRequest(url: url)) }
        #expect(await m.allDownloads().isEmpty)
    }

    @Test("HTTP 404 fails immediately without retries")
    func notFound() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        await #expect(throws: NexusError.httpStatus(404)) {
            _ = try await m.add(NewDownloadRequest(url: server.url(for: "/missing.bin")))
        }
        #expect(server.requests(for: "/missing.bin").count <= 2)
    }

    @Test("Temporary 503 responses are retried until success")
    func serviceUnavailable() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 1 << 20, seed: 9)
        server.register(path: "/busy.bin", data: data, options: .init(statusSequence: [503, 503, 503]))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/busy.bin")))
        let done = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
    }

    @Test("B23: 429 / 503 at the start of a download are retried with backoff, not failed at once")
    func rateLimitedAtStart() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 256 << 10, seed: 23)
        // Enough errors that the add probe and the first start probe both see them.
        server.register(path: "/limited.bin", data: data, options: .init(statusSequence: [429, 429, 429, 503, 429], retryAfter: "0"))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/limited.bin")))
        let done = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
    }

    @Test("B22: a server that always cuts the body short fails after the retry budget instead of looping forever")
    func alwaysTruncated() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 1 << 20, seed: 22)
        server.register(path: "/short.bin", data: data,
                        options: .init(supportsRanges: false, failAfterBytes: 100_000, failureCount: 10_000))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/short.bin")))
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 20)
        #expect(done.status == .failed)
        #expect(done.errorMessage?.isEmpty == false)
        #expect(!FileManager.default.fileExists(atPath: done.destinationURL.path), "no partial file is finalized")
    }

    @Test("Disk full: a file larger than the volume's free space is refused with a clear reason",
          .enabled(if: FileManager.default.fileExists(atPath: "/Volumes/NexusQATiny"), "needs the 20 MB QA volume"))
    func diskFull() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        server.register(path: "/huge.bin", data: DeterministicData.bytes(count: 40 << 20, seed: 40))
        do {
            let item = try await m.add(NewDownloadRequest(url: server.url(for: "/huge.bin"), destinationDirectory: "/Volumes/NexusQATiny"))
            let done = try await waitForStatus(m, item.id, [.completed, .failed])
            #expect(done.status == .failed)
            #expect(done.errorMessage?.contains("disk space") == true, "\(done.errorMessage ?? "")")
        } catch let e as NexusError {
            #expect(e.errorDescription?.contains("disk space") == true, "\(e)")
        }
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes/NexusQATiny")) ?? []
        #expect(!leftovers.contains("huge.bin"))
    }

    @Test("Permission denied and missing folders end in a clear failure, never a crash or a hang")
    func unwritableDestinations() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        server.register(path: "/p.bin", data: DeterministicData.bytes(count: 256 << 10, seed: 41))
        let locked = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-ro-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
                try? FileManager.default.removeItem(at: locked) }
        for dir in [locked.path, "/System/nexus-qa-not-writable"] {
            do {
                let item = try await m.add(NewDownloadRequest(url: server.url(for: "/p.bin"), destinationDirectory: dir))
                let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 20)
                #expect(done.status == .failed, "\(dir)")
                #expect(done.errorMessage?.isEmpty == false)
            } catch let e as NexusError {
                #expect(e.errorDescription?.isEmpty == false, "\(dir): \(e)") // refused when added: also acceptable
            }
        }
        // A missing but creatable folder is created.
        let fresh = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-new-\(UUID().uuidString.prefix(6))/sub")
        defer { try? FileManager.default.removeItem(at: fresh.deletingLastPathComponent()) }
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/p.bin"), destinationDirectory: fresh.path))
        let done = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
    }

    @Test("Expected SHA-256 is enforced")
    func checksum() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 512 << 10, seed: 10)
        server.register(path: "/a.bin", data: data)
        server.register(path: "/b.bin", data: data)
        let good = try await m.add(NewDownloadRequest(url: server.url(for: "/a.bin"), expectedSHA256: EngineHarness.sha256(data).uppercased()))
        let bad = try await m.add(NewDownloadRequest(url: server.url(for: "/b.bin"), expectedSHA256: String(repeating: "0", count: 64)))
        let g = try await waitForStatus(m, good.id, [.completed, .failed])
        let b = try await waitForStatus(m, bad.id, [.completed, .failed])
        #expect(g.status == .completed)
        #expect(g.actualSHA256 == EngineHarness.sha256(data))
        #expect(b.status == .failed)
        #expect(b.errorMessage?.contains("SHA-256") == true)
        #expect(!FileManager.default.fileExists(atPath: b.destinationURL.path), "a mismatching file must not be finalized")
    }

    @Test("Invalid state transitions are rejected")
    func stateMachine() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        server.register(path: "/s.bin", data: DeterministicData.bytes(count: 64 << 10, seed: 11))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/s.bin")))
        _ = try await waitForStatus(m, item.id, [.completed])
        await #expect(throws: NexusError.self) { try await m.resume(item.id) }
        await #expect(throws: NexusError.self) { try await m.pause(item.id) }
    }

    @Test("Duplicate URLs are detected unless explicitly allowed")
    func duplicates() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        server.register(path: "/d.bin", data: DeterministicData.bytes(count: 64 << 10, seed: 12))
        let url = server.url(for: "/d.bin")
        let first = try await m.add(NewDownloadRequest(url: url, startImmediately: false))
        await #expect(throws: NexusError.self) { _ = try await m.add(NewDownloadRequest(url: url)) }
        let second = try await m.add(NewDownloadRequest(url: url, startImmediately: false, allowDuplicate: true))
        #expect(second.fileName != first.fileName, "conflict policy must give the copy a new name")
    }

    @Test("Per-download speed limit is honored")
    func rateLimit() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 2 << 20, seed: 13)
        server.register(path: "/limit.bin", data: data)
        let started = Date()
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/limit.bin"), maxConnections: 4, speedLimit: 512 << 10))
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 30)
        let elapsed = Date().timeIntervalSince(started)
        #expect(done.status == .completed)
        #expect(elapsed >= 2.8, "2 MiB at 512 KiB/s took only \(elapsed) s")
        #expect(elapsed < 12, "took \(elapsed) s")
    }

    @Test("Idle connections split the largest remaining segment")
    func dynamicSplit() async throws {
        let (server, h, m) = try await start()
        defer { server.stop(); h.cleanup() }
        let data = DeterministicData.bytes(count: 8 << 20, seed: 14)
        server.register(path: "/split.bin", data: data, options: .init(etag: "\"p\"", bytesPerSecond: 4 << 20))
        let item = try await m.add(NewDownloadRequest(url: server.url(for: "/split.bin"), maxConnections: 4,
                                                      startImmediately: false))
        // Seed a half-finished transfer: segment 0 complete on disk, segment 1 untouched.
        let half = Int64(data.count / 2)
        let partial = URL(fileURLWithPath: item.destinationURL.path + ".nexuspart")
        var seeded = data.prefix(Int(half))
        seeded.append(Data(count: data.count - Int(half)))
        try seeded.write(to: partial)
        try await h.repository.replaceSegments([
            DownloadSegment(downloadID: item.id, index: 0, start: 0, end: half - 1, downloaded: half),
            DownloadSegment(downloadID: item.id, index: 1, start: half, end: Int64(data.count) - 1),
        ], for: item.id)
        try await m.resume(item.id)
        let done = try await waitForStatus(m, item.id, [.completed, .failed], timeout: 60)
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try EngineHarness.sha256(file: done.destinationURL) == EngineHarness.sha256(data))
        let segments = try await h.repository.fetchSegments(for: item.id)
        #expect(SegmentPlanner.validateCoverage(segments, totalSize: Int64(data.count)))
        #expect(segments.count > 2, "the remaining segment should have been split, got \(segments.count)")
        // Nothing before the half-way point was downloaded again.
        let starts = server.requests(for: "/split.bin").compactMap(\.range)
            .compactMap { $0.split(separator: "=").last?.split(separator: "-").first.flatMap { Int64($0) } }
            .filter { $0 != 0 }
        #expect(starts.allSatisfy { $0 >= half }, "requested starts \(starts)")
    }
}
