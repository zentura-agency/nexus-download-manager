import AVFoundation
import Foundation
import NexusCore
import Testing
@testable import NexusMedia

@Suite("Media muxer (real AVFoundation media)", .serialized)
struct MediaMuxerTests {
    @Test("H.264 video + AAC audio generated with AVAssetWriter mux into one MP4 with both tracks")
    func muxRealMedia() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let video = tmp.sub("video.mp4"), audio = tmp.sub("audio.m4a"), output = tmp.sub("out.mp4")
        try await TestMediaFactory.makeH264Video(at: video)
        try await TestMediaFactory.makeAACAudio(at: audio)
        #expect(try await TestMediaFactory.trackCounts(of: video) == (1, 0))
        #expect(try await TestMediaFactory.trackCounts(of: audio) == (0, 1))

        try await MediaMuxer().mux(videoURL: video, audioURL: audio, outputURL: output)

        let counts = try await TestMediaFactory.trackCounts(of: output)
        #expect(counts.video == 1)
        #expect(counts.audio == 1)
        let duration = try await AVURLAsset(url: output).load(.duration)
        #expect(duration.seconds > 0.5)
    }

    @Test("End-to-end DASH (SegmentBase single files) with the real muxer")
    func dashWithRealMedia() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let video = tmp.sub("src-video.mp4"), audio = tmp.sub("src-audio.m4a")
        try await TestMediaFactory.makeH264Video(at: video)
        try await TestMediaFactory.makeAACAudio(at: audio)
        let base = "http://127.0.0.1:8080/real/"
        let fetcher = FakeHTTPFetcher()
        fetcher.set(base + "manifest.mpd", text: DASHFixtures.segmentBase)
        fetcher.set(base + "media/video-360.mp4", try Data(contentsOf: video))
        fetcher.set(base + "media/audio.m4a", try Data(contentsOf: audio))

        let variants = try await MediaDetector(fetcher: fetcher)
            .inspect(url: try #require(URL(string: base + "manifest.mpd")), headers: [])
        let variant = try #require(variants.first)
        #expect(variant.representationID == "1" && variant.audioRepresentationID == "2")
        let request = try MediaDownloadRequestBuilder.makeRequest(
            candidate: MediaCandidate(url: variant.url, kind: .dash, pageTitle: "Real Clip"), variant: variant)
        #expect(request.fileName == "Real Clip [360p].mp4")

        let item = DownloadItem(kind: request.kind, source: request.source, url: request.url,
                                fileName: request.fileName ?? "x.mp4", destinationDirectory: tmp.url.path,
                                mediaVariantJSON: request.mediaVariantJSON)
        let output = tmp.sub(item.fileName)
        try await DASHDownloadHandler(fetcher: fetcher)
            .download(item: item, headers: [], workingDirectory: tmp.sub("work"), outputURL: output) { _, _ in }
        let counts = try await TestMediaFactory.trackCounts(of: output)
        #expect(counts.video == 1 && counts.audio == 1)
    }

    @Test("Unreadable inputs fail with a NexusError")
    func garbage() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        try Data("not media".utf8).write(to: tmp.sub("v.mp4"))
        try Data("not media".utf8).write(to: tmp.sub("a.m4a"))
        await #expect(throws: NexusError.self) {
            try await MediaMuxer().mux(videoURL: tmp.sub("v.mp4"), audioURL: tmp.sub("a.m4a"), outputURL: tmp.sub("o.mp4"))
        }
        #expect(!FileManager.default.fileExists(atPath: tmp.sub("o.mp4").path))
    }

    @Test("A cancelled task does not produce output")
    func cancelled() async throws {
        let tmp = try TempDir(); defer { tmp.cleanup() }
        let video = tmp.sub("video.mp4"), audio = tmp.sub("audio.m4a"), output = tmp.sub("out.mp4")
        try await TestMediaFactory.makeH264Video(at: video)
        try await TestMediaFactory.makeAACAudio(at: audio)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await MediaMuxer().mux(videoURL: video, audioURL: audio, outputURL: output)
        }
        let result = await task.result
        guard case .failure(let error) = result else { Issue.record("expected cancellation"); return }
        #expect(isCancellation(error))
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }
}
