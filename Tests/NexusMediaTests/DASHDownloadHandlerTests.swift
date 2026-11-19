import Foundation
import NexusCore
import Testing
@testable import NexusMedia

@Suite("DASH download handler")
struct DASHDownloadHandlerTests {
    static let base = "http://127.0.0.1:8080/dash/"
    static let fast = RetryPolicy(maxAttempts: 1, baseDelay: 0, maxDelay: 0, jitter: 0)

    static let mpd = """
    <?xml version="1.0"?>
    <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT12S">
      <Period>
        <AdaptationSet contentType="video" mimeType="video/mp4">
          <SegmentTemplate timescale="1000" duration="4000" initialization="$RepresentationID$/init.mp4"
                           media="$RepresentationID$/$Number%03d$.m4s"/>
          <Representation id="hi" bandwidth="2000000" width="1280" height="720" codecs="avc1.4d401f"/>
          <Representation id="lo" bandwidth="500000" width="640" height="360" codecs="avc1.42c01e"/>
        </AdaptationSet>
        <AdaptationSet contentType="audio" mimeType="audio/mp4">
          <Representation id="aud" bandwidth="128000" codecs="mp4a.40.2">
            <SegmentTemplate timescale="48000" initialization="aud/init.mp4" media="aud/$Time$.m4s">
              <SegmentTimeline><S t="0" d="192000" r="-1"/></SegmentTimeline>
            </SegmentTemplate>
          </Representation>
        </AdaptationSet>
      </Period>
    </MPD>
    """

    /// Serves `mpd` plus all its segments; returns expected concatenations per representation.
    static func serve(_ fetcher: FakeHTTPFetcher) -> [String: Data] {
        fetcher.set(base + "stream.mpd", text: mpd, mimeType: "application/dash+xml")
        var expected: [String: Data] = [:]
        for rep in ["hi", "lo"] {
            var d = Data("\(rep)-INIT".utf8)
            fetcher.set(base + "\(rep)/init.mp4", d)
            for n in 1...3 {
                let body = MediaTestItems.payload(rep, n)
                fetcher.set(base + String(format: "%@/%03d.m4s", rep, n), body)
                d.append(body)
            }
            expected[rep] = d
        }
        var a = Data("aud-INIT".utf8)
        fetcher.set(base + "aud/init.mp4", a)
        for t in stride(from: 0, to: 576_000, by: 192_000) {
            let body = MediaTestItems.payload("aud", t)
            fetcher.set(base + "aud/\(t).m4s", body)
            a.append(body)
        }
        expected["aud"] = a
        return expected
    }

    static func variant(video: String?, audio: String?) -> MediaVariant {
        MediaVariant(id: "d", kind: .dash, url: URL(string: base + "stream.mpd")!, representationID: video,
                     audioRepresentationID: audio, height: 720, outputExtension: "mp4", label: "720p")
    }

    @Test("Video and audio tracks are downloaded, concatenated per track and muxed")
    func endToEnd() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serve(fetcher)
        let muxer = RecordingMuxer()
        let variant = Self.variant(video: "hi", audio: "aud")
        let item = try MediaTestItems.item(kind: .dash, url: variant.url, variant: variant, directory: tmp.url,
                                           fileName: "Show.mp4")
        let progress = ProgressRecorder()
        let handler = DASHDownloadHandler(fetcher: fetcher, muxer: muxer, retryPolicy: Self.fast)
        #expect(handler.canHandle(.dash) && !handler.canHandle(.hls))
        try await handler.download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("Show.mp4"),
                                   progress: progress.callback)
        #expect(try Data(contentsOf: tmp.sub("Show.mp4")) == RecordingMuxer.marker)
        let call = try #require(muxer.recorded.first)
        #expect(call.video == expected["hi"])
        #expect(call.audio == expected["aud"])
        #expect(fetcher.count(Self.base + "lo/init.mp4") == 0)
        let total = Int64((expected["hi"]?.count ?? 0) + (expected["aud"]?.count ?? 0))
        #expect(progress.last?.0 == total && progress.last?.1 == total)
    }

    @Test("Video-only selection is concatenated straight into the output")
    func videoOnly() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serve(fetcher)
        let muxer = RecordingMuxer()
        let variant = Self.variant(video: "lo", audio: nil)
        let item = try MediaTestItems.item(kind: .dash, url: variant.url, variant: variant, directory: tmp.url)
        try await DASHDownloadHandler(fetcher: fetcher, muxer: muxer, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("v.mp4")) { _, _ in }
        #expect(try Data(contentsOf: tmp.sub("v.mp4")) == expected["lo"])
        #expect(muxer.recorded.isEmpty)
    }

    @Test("Without a stored variant the best video is paired with the best audio")
    func automaticSelection() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serve(fetcher)
        let muxer = RecordingMuxer()
        let item = try MediaTestItems.item(kind: .dash, url: URL(string: Self.base + "stream.mpd")!, variant: nil,
                                           directory: tmp.url)
        try await DASHDownloadHandler(fetcher: fetcher, muxer: muxer, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("o.mp4")) { _, _ in }
        #expect(muxer.recorded.first?.video == expected["hi"])
        #expect(muxer.recorded.first?.audio == expected["aud"])
    }

    @Test("Mux failure keeps <name>.video.mp4 and <name>.audio.m4a and reports where they are")
    func muxFailureFallback() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serve(fetcher) // payloads are not real media: the real muxer must fail
        let variant = Self.variant(video: "hi", audio: "aud")
        let item = try MediaTestItems.item(kind: .dash, url: variant.url, variant: variant, directory: tmp.url,
                                           fileName: "Show.mp4")
        let output = tmp.sub("Show.mp4")
        var message = ""
        await #expect {
            try await DASHDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
                .download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: output) { _, _ in }
        } throws: { error in
            message = error.localizedDescription
            guard case NexusError.unsupported = error else { return false }
            return true
        }
        #expect(message.contains("Show.video.mp4"))
        #expect(message.contains("Show.audio.m4a"))
        #expect(message.contains(tmp.url.lastPathComponent))
        #expect(try Data(contentsOf: tmp.sub("Show.video.mp4")) == expected["hi"])
        #expect(try Data(contentsOf: tmp.sub("Show.audio.m4a")) == expected["aud"])
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("SegmentList with byte ranges")
    func segmentListRanges() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let blob = MediaTestItems.payload("blob", 0, size: 1000)
        fetcher.set(Self.base + "list/video.mp4", blob)
        fetcher.set(Self.base + "list/init.mp4", Data("INIT".utf8))
        fetcher.set(Self.base + "list/s1.m4s", Data("S1".utf8))
        fetcher.set(Self.base + "list.mpd", text: DASHFixtures.segmentList.replacingOccurrences(
            of: "https://media.example.com/list/video.mp4", with: Self.base + "list/video.mp4"))
        let variant = MediaVariant(id: "l", kind: .dash, url: URL(string: Self.base + "list.mpd")!, representationID: "v",
                                   outputExtension: "mp4", label: "")
        let item = try MediaTestItems.item(kind: .dash, url: variant.url, variant: variant, directory: tmp.url)
        try await DASHDownloadHandler(fetcher: fetcher, retryPolicy: Self.fast)
            .download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("l.mp4")) { _, _ in }
        var expected = Data("INITS1".utf8)
        expected.append(blob.subdata(in: 100..<200))
        #expect(try Data(contentsOf: tmp.sub("l.mp4")) == expected)
    }

    @Test("Protected and unknown representations are refused")
    func refusals() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "drm.mpd", text: DASHFixtures.protected)
        _ = Self.serve(fetcher)
        let drm = MediaVariant(id: "x", kind: .dash, url: URL(string: Self.base + "drm.mpd")!, representationID: "v",
                               outputExtension: "mp4", label: "")
        let drmItem = try MediaTestItems.item(kind: .dash, url: drm.url, variant: drm, directory: tmp.url)
        await #expect {
            try await DASHDownloadHandler(fetcher: fetcher)
                .download(item: drmItem, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("x.mp4")) { _, _ in }
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
        let missing = Self.variant(video: "nope", audio: nil)
        let missingItem = try MediaTestItems.item(kind: .dash, url: missing.url, variant: missing, directory: tmp.url)
        await #expect(throws: NexusError.self) {
            try await DASHDownloadHandler(fetcher: fetcher)
                .download(item: missingItem, headers: [], workingDirectory: tmp.sub("w2"), outputURL: tmp.sub("y.mp4")) { _, _ in }
        }
    }

    @Test("Router dispatches by download kind")
    func router() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let fetcher = FakeHTTPFetcher()
        let expected = Self.serve(fetcher)
        let router = MediaDownloadRouter(fetcher: fetcher, muxer: RecordingMuxer())
        #expect(router.canHandle(.hls) && router.canHandle(.dash) && !router.canHandle(.http))
        let variant = Self.variant(video: "lo", audio: nil)
        let item = try MediaTestItems.item(kind: .dash, url: variant.url, variant: variant, directory: tmp.url)
        try await router.download(item: item, headers: [], workingDirectory: tmp.sub("w"), outputURL: tmp.sub("r.mp4")) { _, _ in }
        #expect(try Data(contentsOf: tmp.sub("r.mp4")) == expected["lo"])
        let http = DownloadItem(kind: .http, url: variant.url, fileName: "x", destinationDirectory: tmp.url.path)
        await #expect(throws: NexusError.self) {
            try await router.download(item: http, headers: [], workingDirectory: tmp.sub("w3"), outputURL: tmp.sub("z")) { _, _ in }
        }
    }
}
