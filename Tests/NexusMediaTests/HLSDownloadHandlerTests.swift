import Foundation
import NexusCore
import Testing
@testable import NexusMedia

@Suite("HLS download handler")
struct HLSDownloadHandlerTests {
    static let base = "http://127.0.0.1:8080/vod/"
    static let fast = RetryPolicy(maxAttempts: 2, baseDelay: 0, maxDelay: 0, jitter: 0)

    /// Serves a TS media playlist with `count` segments and returns the expected concatenation.
    static func serveTS(_ fetcher: FakeHTTPFetcher, name: String = "index.m3u8", track: String = "v",
                        count: Int = 6, ext: String = "ts") -> Data {
        var playlist = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n"
        var expected = Data()
        for i in 0..<count {
            let segName = "\(track)seg\(i).\(ext)"
            playlist += "#EXTINF:4.0,\n\(i.isMultiple(of: 2) ? segName : base + segName)\n"
            let body = MediaTestItems.payload(track, i)
            fetcher.set(base + segName, body)
            expected.append(body)
        }
        playlist += "#EXT-X-ENDLIST\n"
        fetcher.set(base + name, text: playlist, mimeType: "application/vnd.apple.mpegurl")
        return expected
    }

    static func variant(_ url: String, audio: String? = nil, ext: String = "ts") -> MediaVariant {
        MediaVariant(id: "v", kind: .hls, url: URL(string: url)!, audioURL: audio.flatMap { URL(string: $0) },
                     height: 720, bandwidth: 800_000, outputExtension: ext, label: "720p")
    }

    @Test("TS segments are downloaded (bounded concurrency) and concatenated in order")
    func endToEndTS() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serveTS(fetcher, count: 12)
        for i in 0..<12 { fetcher.setDelay(Self.base + "vseg\(i).ts", .milliseconds(20)) }
        let variant = Self.variant(Self.base + "index.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url,
                                           referrer: URL(string: "https://page.example.com/watch"))
        let output = tmp.sub("Show.ts")
        let progress = ProgressRecorder()
        let handler = HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
        #expect(handler.canHandle(.hls) && !handler.canHandle(.dash) && !handler.canHandle(.http))

        try await handler.download(item: item, headers: [HTTPHeader(name: "User-Agent", value: "Nexus")],
                                   workingDirectory: tmp.sub("work"), outputURL: output, progress: progress.callback)

        #expect(try Data(contentsOf: output) == expected)
        #expect(fetcher.peakConcurrentDownloads <= 4)
        #expect(fetcher.peakConcurrentDownloads >= 2)
        let last = try #require(progress.last)
        #expect(last.0 == Int64(expected.count) && last.1 == Int64(expected.count))
        #expect(progress.all.allSatisfy { done, total in total.map { $0 >= done } ?? true })
        let sent = try #require(fetcher.headers(for: Self.base + "vseg0.ts"))
        #expect(sent.contains(HTTPHeader(name: "Referer", value: "https://page.example.com/watch")))
        #expect(sent.contains(HTTPHeader(name: "User-Agent", value: "Nexus")))
    }

    @Test("N1: segment failures while offline wait for the network instead of failing the download")
    func waitsWhileOffline() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serveTS(fetcher, count: 4)
        // A 1.5 s outage: every request fails while it lasts (far more failures than the retry
        // policy allows); then the network is back and requests succeed.
        let segment = Self.base + "vseg1.ts"
        fetcher.fail(segment, times: 1_000, with: .network("offline", retryable: true))
        let outage = Outage()
        Task { try? await Task.sleep(nanoseconds: 1_500_000_000); fetcher.fail(segment, times: 0); outage.end() }
        let variant = Self.variant(Self.base + "index.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url, referrer: nil)
        let handler = HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
        try await MediaThrottle.$isOnline.withValue({ outage.isOver }) {
            try await handler.download(item: item, headers: [], workingDirectory: tmp.sub("work"),
                                       outputURL: tmp.sub("out.ts"), progress: { _, _ in })
        }
        #expect(try Data(contentsOf: tmp.sub("out.ts")) == expected)
    }

    @Test("B33: speed limits apply to HLS (every segment's bytes pass through the throttle)")
    func throttled() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serveTS(fetcher, count: 6)
        let variant = Self.variant(Self.base + "index.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url, referrer: nil)
        let counted = ByteCounter()
        let handler = HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
        try await MediaThrottle.$consume.withValue({ bytes in await counted.add(bytes) }) {
            try await handler.download(item: item, headers: [], workingDirectory: tmp.sub("work"),
                                       outputURL: tmp.sub("out.ts"), progress: { _, _ in })
        }
        #expect(await counted.total == expected.count)
    }

    @Test("fMP4: EXT-X-MAP init sections and BYTERANGE segments (206 and servers that ignore Range)",
          arguments: [false, true])
    func fragmentedMP4(serverIgnoresRange: Bool) async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let blob = MediaTestItems.payload("blob", 0, size: 4000)
        let initA = Data("INIT-A".utf8), initB = Data("INIT-B".utf8)
        fetcher.set(Self.base + "all.mp4", blob, ignoresRange: serverIgnoresRange)
        fetcher.set(Self.base + "initA.mp4", initA)
        fetcher.set(Self.base + "initB.mp4", initB)
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:4
        #EXT-X-MAP:URI="initA.mp4"
        #EXTINF:4,
        #EXT-X-BYTERANGE:1000@0
        all.mp4
        #EXTINF:4,
        #EXT-X-BYTERANGE:500
        all.mp4
        #EXT-X-DISCONTINUITY
        #EXT-X-MAP:URI="initB.mp4"
        #EXTINF:2,
        #EXT-X-BYTERANGE:250@3000
        all.mp4
        #EXT-X-ENDLIST
        """
        fetcher.set(Self.base + "fmp4.m3u8", text: playlist)
        let variant = Self.variant(Self.base + "fmp4.m3u8", ext: "mp4")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url,
                                           fileName: "Show.mp4")
        let output = tmp.sub("Show.mp4")
        try await HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: tmp.sub("work"), outputURL: output) { _, _ in }

        var expected = initA
        expected.append(blob.subdata(in: 0..<1000))
        expected.append(blob.subdata(in: 1000..<1500))
        expected.append(initB)
        expected.append(blob.subdata(in: 3000..<3250))
        #expect(try Data(contentsOf: output) == expected)
        let rangeHeader = fetcher.headers(for: Self.base + "all.mp4")?.first { $0.name == "Range" }?.value
        #expect(rangeHeader?.hasPrefix("bytes=") == true)
    }

    @Test("Master playlist without stored variant: best variant and its audio rendition are used")
    func masterFallback() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Main",DEFAULT=YES,URI="audio.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=100000,RESOLUTION=320x180,AUDIO="a"
        low.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=1280x720,AUDIO="a"
        high.m3u8
        """
        fetcher.set(Self.base + "master.m3u8", text: master)
        let expected = Self.serveTS(fetcher, name: "high.m3u8", count: 3)
        let expectedAudio = Self.serveTS(fetcher, name: "audio.m3u8", track: "a", count: 3, ext: "aac")
        let item = try MediaTestItems.item(kind: .hls, url: URL(string: Self.base + "master.m3u8")!, variant: nil,
                                           directory: tmp.url)
        let output = tmp.sub("Show.ts")
        try await HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: tmp.sub("work"), outputURL: output) { _, _ in }
        #expect(try Data(contentsOf: output) == expected)
        #expect(fetcher.count(Self.base + "low.m3u8") == 0)
        // TS video + separate audio: audio kept alongside as "<name>.audio.<ext>".
        #expect(try Data(contentsOf: tmp.sub("Show.audio.aac")) == expectedAudio)
    }

    @Test("Resume skips segments completed by an earlier attempt")
    func resume() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serveTS(fetcher, count: 6)
        fetcher.fail(Self.base + "vseg3.ts", times: 1, with: .httpStatus(404))
        let variant = Self.variant(Self.base + "index.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url)
        let work = tmp.sub("work"), output = tmp.sub("Show.ts")
        let handler = HLSDownloadHandler(fetcher: fetcher, maxConcurrentSegments: 1, retryPolicy: .none)

        await #expect(throws: NexusError.httpStatus(404)) {
            try await handler.download(item: item, headers: [], workingDirectory: work, outputURL: output) { _, _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        for i in 0..<3 { #expect(fetcher.count(Self.base + "vseg\(i).ts") == 1) }

        let progress = ProgressRecorder()
        try await handler.download(item: item, headers: [], workingDirectory: work, outputURL: output,
                                   progress: progress.callback)
        #expect(try Data(contentsOf: output) == expected)
        for i in 0..<3 { #expect(fetcher.count(Self.base + "vseg\(i).ts") == 1, "segment \(i) re-fetched") }
        #expect(fetcher.count(Self.base + "vseg3.ts") == 2)
        for i in 4..<6 { #expect(fetcher.count(Self.base + "vseg\(i).ts") == 1) }
        #expect(progress.last?.0 == Int64(expected.count))
    }

    @Test("Segments from a different plan are discarded instead of being mixed in")
    func stalePlan() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let work = tmp.sub("work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: work.appendingPathComponent("v-000000.seg"))
        try Data("other-plan".utf8).write(to: work.appendingPathComponent(WorkingDirectory.signatureFile))
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serveTS(fetcher, count: 2)
        let variant = Self.variant(Self.base + "index.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url)
        try await HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: work, outputURL: tmp.sub("Show.ts")) { _, _ in }
        #expect(try Data(contentsOf: tmp.sub("Show.ts")) == expected)
    }

    @Test("Transient segment failures are retried")
    func retry() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serveTS(fetcher, count: 3)
        fetcher.fail(Self.base + "vseg1.ts", times: 1, with: .network("reset", retryable: true))
        let variant = Self.variant(Self.base + "index.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url)
        try await HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("Show.ts")) { _, _ in }
        #expect(try Data(contentsOf: tmp.sub("Show.ts")) == expected)
        #expect(fetcher.count(Self.base + "vseg1.ts") == 2)
    }

    @Test("Cancellation stops in-flight segment downloads promptly")
    func cancellation() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        _ = Self.serveTS(fetcher, count: 8)
        for i in 0..<8 { fetcher.setDelay(Self.base + "vseg\(i).ts", .seconds(30)) }
        let variant = Self.variant(Self.base + "index.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url)
        let output = tmp.sub("Show.ts")
        let handler = HLSDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
        let work = tmp.sub("w")
        let task = Task {
            try await handler.download(item: item, headers: [], workingDirectory: work, outputURL: output) { _, _ in }
        }
        try await waitUntil { fetcher.count(Self.base + "vseg0.ts") > 0 }
        let started = ContinuousClock.now
        task.cancel()
        let result = await task.result
        #expect(ContinuousClock.now - started < .seconds(5))
        guard case .failure(let error) = result else { Issue.record("expected cancellation"); return }
        #expect(isCancellation(error))
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(fetcher.count(Self.base + "vseg7.ts") == 0) // never started beyond the concurrency bound
    }

    @Test("fMP4 with separate audio rendition is muxed; failure keeps both tracks")
    func fmp4AudioMux() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        func serve(_ track: String, count: Int) -> Data {
            var playlist = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-MAP:URI=\"\(track)-init.mp4\"\n"
            var expected = Data("\(track)-INIT".utf8)
            fetcher.set(Self.base + "\(track)-init.mp4", expected)
            for i in 0..<count {
                playlist += "#EXTINF:4,\n\(track)\(i).m4s\n"
                let body = MediaTestItems.payload(track, i)
                fetcher.set(Self.base + "\(track)\(i).m4s", body)
                expected.append(body)
            }
            fetcher.set(Self.base + "\(track).m3u8", text: playlist + "#EXT-X-ENDLIST\n")
            return expected
        }
        let expectedVideo = serve("video", count: 3)
        let expectedAudio = serve("audio", count: 2)
        let variant = Self.variant(Self.base + "video.m3u8", audio: Self.base + "audio.m3u8", ext: "mp4")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url,
                                           fileName: "Show.mp4")

        let muxer = RecordingMuxer()
        try await HLSDownloadHandler(fetcher: fetcher, muxer: muxer, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: tmp.sub("w1"), outputURL: tmp.sub("Show.mp4")) { _, _ in }
        #expect(try Data(contentsOf: tmp.sub("Show.mp4")) == RecordingMuxer.marker)
        #expect(muxer.recorded.first?.video == expectedVideo)
        #expect(muxer.recorded.first?.audio == expectedAudio)

        let failing = RecordingMuxer(failure: .unsupported("boom"))
        await #expect {
            try await HLSDownloadHandler(fetcher: fetcher, muxer: failing, retryPolicy: Self.fast)
                .download(item: item, headers: [], workingDirectory: tmp.sub("w2"), outputURL: tmp.sub("Other.mp4")) { _, _ in }
        } throws: { error in
            "\(error.localizedDescription)".contains("Other.video.mp4")
        }
        #expect(try Data(contentsOf: tmp.sub("Other.video.mp4")) == expectedVideo)
        #expect(try Data(contentsOf: tmp.sub("Other.audio.m4a")) == expectedAudio)
    }

    @Test("Encrypted playlists are refused before any segment is fetched")
    func encrypted() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "enc.m3u8", text: """
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.com/key"
        #EXTINF:4,
        a.ts
        #EXT-X-ENDLIST
        """)
        let variant = Self.variant(Self.base + "enc.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url)
        await #expect {
            try await HLSDownloadHandler(fetcher: fetcher)
                .download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("x.ts")) { _, _ in }
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
        #expect(fetcher.totalCount == 1)
    }

    @Test("Segment URLs with non-HTTP schemes are rejected")
    func schemeValidation() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "evil.m3u8", text: "#EXTM3U\n#EXTINF:1,\nfile:///etc/passwd\n#EXT-X-ENDLIST\n")
        let variant = Self.variant(Self.base + "evil.m3u8")
        let item = try MediaTestItems.item(kind: .hls, url: variant.url, variant: variant, directory: tmp.url)
        await #expect(throws: NexusError.unsupportedScheme("file")) {
            try await HLSDownloadHandler(fetcher: fetcher)
                .download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("x.ts")) { _, _ in }
        }
        #expect(fetcher.totalCount == 1)
    }
}

actor ByteCounter {
    private(set) var total = 0
    func add(_ n: Int) { total += n }
}


final class Outage: @unchecked Sendable {
    private let lock = NSLock()
    private var over = false
    var isOver: Bool { lock.withLock { over } }
    func end() { lock.withLock { over = true } }
}
