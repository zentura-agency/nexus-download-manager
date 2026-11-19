import Foundation
import NexusCore
import Testing
@testable import NexusMedia

@Suite("Media classification")
struct MediaClassificationTests {
    let detector = MediaDetector(fetcher: FakeHTTPFetcher())

    @Test("Classifies by MIME type", arguments: [
        ("video/mp4", MediaKind.directVideo), ("video/webm; codecs=vp9", .directVideo), ("audio/mpeg", .directAudio),
        ("application/vnd.apple.mpegurl", .hls), ("application/x-mpegURL", .hls), ("audio/mpegurl", .hls),
        ("audio/x-mpegurl", .hls), ("application/dash+xml", .dash),
    ])
    func byMIME(mime: String, kind: MediaKind) throws {
        let url = try #require(URL(string: "https://example.com/stream"))
        #expect(detector.classify(url: url, mimeType: mime) == kind)
    }

    @Test("Classifies by extension", arguments: [
        ("mp4", MediaKind.directVideo), ("m4v", .directVideo), ("webm", .directVideo), ("mov", .directVideo),
        ("mkv", .directVideo), ("mp3", .directAudio), ("m4a", .directAudio), ("aac", .directAudio),
        ("ogg", .directAudio), ("opus", .directAudio), ("flac", .directAudio), ("wav", .directAudio),
        ("m3u8", .hls), ("M3U8", .hls), ("mpd", .dash),
    ])
    func byExtension(ext: String, kind: MediaKind) throws {
        let url = try #require(URL(string: "https://example.com/path/file.\(ext)?sig=abc"))
        #expect(detector.classify(url: url, mimeType: nil) == kind)
        #expect(detector.classify(url: url, mimeType: "application/octet-stream") == kind)
    }

    @Test("Non-media resources are not classified")
    func nonMedia() throws {
        #expect(detector.classify(url: try #require(URL(string: "https://example.com/a.zip")), mimeType: nil) == nil)
        #expect(detector.classify(url: try #require(URL(string: "https://example.com/page")), mimeType: "text/html") == nil)
    }

    @Test("MIME type wins over extension")
    func mimeWins() throws {
        let url = try #require(URL(string: "https://example.com/video.mp4"))
        #expect(detector.classify(url: url, mimeType: "application/vnd.apple.mpegurl") == .hls)
    }
}

@Suite("Media inspection")
struct MediaInspectionTests {
    static let base = "http://127.0.0.1:8080/show/"

    @Test("Direct files yield one variant without network access")
    func direct() async throws {
        let fetcher = FakeHTTPFetcher()
        let detector = MediaDetector(fetcher: fetcher)
        let variants = try await detector.inspect(url: try #require(URL(string: "http://127.0.0.1/clip.webm")), headers: [])
        #expect(variants.count == 1)
        #expect(variants[0].kind == .directVideo)
        #expect(variants[0].outputExtension == "webm")
        #expect(fetcher.totalCount == 0)
    }

    @Test("HLS master: variants sorted best first, audio URL resolved, duration from probed playlist")
    func hlsMaster() async throws {
        let fetcher = FakeHTTPFetcher()
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",DEFAULT=YES,URI="audio/en.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2",AUDIO="aud"
        360.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",AUDIO="aud"
        1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=96000,CODECS="mp4a.40.2"
        audio-only.m3u8
        """
        let media = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXT-X-MAP:URI="init.mp4"
        #EXTINF:6,
        a.m4s
        #EXTINF:4,
        b.m4s
        #EXT-X-ENDLIST
        """
        fetcher.set(Self.base + "master.m3u8", text: master, mimeType: "application/vnd.apple.mpegurl")
        fetcher.set(Self.base + "1080.m3u8", text: media)
        fetcher.set(Self.base + "audio/en.m3u8", text: media)
        let variants = try await MediaDetector(fetcher: fetcher)
            .inspect(url: try #require(URL(string: Self.base + "master.m3u8")), headers: [])
        #expect(variants.map(\.height) == [1080, 360, nil])
        let best = variants[0]
        #expect(best.kind == .hls)
        #expect(best.url.absoluteString == Self.base + "1080.m3u8")
        #expect(best.audioURL?.absoluteString == Self.base + "audio/en.m3u8")
        #expect(best.durationSeconds == 10)
        #expect(best.outputExtension == "mp4")
        #expect(best.estimatedSizeBytes == 5_000_000)
        #expect(best.label.hasPrefix("1080p"))
        #expect(variants[2].outputExtension == "m4a")
        #expect(variants[2].label.hasPrefix("Audio"))
        #expect(fetcher.count(Self.base + "360.m3u8") == 0) // only the best variant is probed
    }

    @Test("HLS master whose media playlists are encrypted is rejected")
    func hlsMasterEncrypted() async throws {
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "m.m3u8", text: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nv.m3u8\n")
        fetcher.set(Self.base + "v.m3u8", text: "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXTINF:1,\na.ts\n#EXT-X-ENDLIST\n")
        let detector = MediaDetector(fetcher: fetcher)
        await #expect {
            _ = try await detector.inspect(url: try #require(URL(string: Self.base + "m.m3u8")), headers: [])
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
    }

    @Test("HLS media playlist yields one variant with summed duration")
    func hlsMedia() async throws {
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "index.m3u8", text: HLSFixtures.tsMedia)
        let variants = try await MediaDetector(fetcher: fetcher)
            .inspect(url: try #require(URL(string: Self.base + "index.m3u8")), headers: [])
        #expect(variants.count == 1)
        #expect(variants[0].durationSeconds == 23.75)
        #expect(variants[0].outputExtension == "ts")
    }

    @Test("DASH: each video representation paired with the best audio representation")
    func dash() async throws {
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "manifest.mpd", text: DASHFixtures.numberTemplate, mimeType: "application/dash+xml")
        let variants = try await MediaDetector(fetcher: fetcher)
            .inspect(url: try #require(URL(string: Self.base + "manifest.mpd")), headers: [])
        #expect(variants.count == 2)
        #expect(variants.map(\.representationID) == ["v1080", "v720"])
        #expect(variants.allSatisfy { $0.audioRepresentationID == "a128" })
        #expect(variants[0].kind == .dash)
        #expect(variants[0].bandwidth == 4_128_000)
        #expect(variants[0].durationSeconds == 20)
        #expect(variants[0].estimatedSizeBytes == 10_320_000)
        #expect(variants[0].outputExtension == "mp4")
    }

    @Test("DASH with DRM or live type is rejected")
    func dashRejected() async throws {
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "drm.mpd", text: DASHFixtures.protected)
        fetcher.set(Self.base + "live.mpd", text: DASHFixtures.dynamic)
        let detector = MediaDetector(fetcher: fetcher)
        await #expect {
            _ = try await detector.inspect(url: try #require(URL(string: Self.base + "drm.mpd")), headers: [])
        } throws: { error in
            guard case NexusError.protectedContent = error else { return false }
            return true
        }
        await #expect(throws: NexusError.unsupported("live streams")) {
            _ = try await detector.inspect(url: try #require(URL(string: Self.base + "live.mpd")), headers: [])
        }
    }

    @Test("Unclassified URLs are sniffed; non-media is unsupported")
    func sniffing() async throws {
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "play?id=1", text: HLSFixtures.tsMedia, mimeType: "text/plain")
        fetcher.set(Self.base + "page", text: "<html></html>", mimeType: "text/html")
        let detector = MediaDetector(fetcher: fetcher)
        let variants = try await detector.inspect(url: try #require(URL(string: Self.base + "play?id=1")), headers: [])
        #expect(variants.first?.kind == .hls)
        await #expect(throws: NexusError.self) {
            _ = try await detector.inspect(url: try #require(URL(string: Self.base + "page")), headers: [])
        }
    }

    @Test("Manifest size cap and non-HTTP schemes")
    func limits() async throws {
        let fetcher = FakeHTTPFetcher()
        fetcher.set(Self.base + "big.m3u8", Data(count: MediaLimits.maxManifestBytes + 1))
        let detector = MediaDetector(fetcher: fetcher)
        await #expect(throws: NexusError.self) {
            _ = try await detector.inspect(url: try #require(URL(string: Self.base + "big.m3u8")), headers: [])
        }
        await #expect(throws: NexusError.self) {
            _ = try await detector.inspect(url: try #require(URL(string: "file:///etc/passwd.m3u8")), headers: [])
        }
        await #expect(throws: NexusError.httpStatus(404)) {
            _ = try await detector.inspect(url: try #require(URL(string: Self.base + "missing.m3u8")), headers: [])
        }
    }
}

@Suite("Media download request builder")
struct MediaDownloadRequestBuilderTests {
    let page = URL(string: "https://www.example.com/watch/123")!

    @Test("HLS variant → .hls request with sanitized \"<title> [<height>p].<ext>\" name")
    func hls() throws {
        let variant = MediaVariant(id: "hls-1", kind: .hls, url: URL(string: "https://cdn.example.com/1080.m3u8")!,
                                   audioURL: URL(string: "https://cdn.example.com/a.m3u8")!, width: 1920, height: 1080,
                                   bandwidth: 5_000_000, outputExtension: "ts", label: "1080p")
        let candidate = MediaCandidate(url: URL(string: "https://cdn.example.com/master.m3u8")!, kind: .hls,
                                       pageURL: page, pageTitle: "  My: Great/Video \n Title ")
        let request = try MediaDownloadRequestBuilder.makeRequest(
            candidate: candidate, variant: variant,
            headers: [HTTPHeader(name: "Cookie", value: "secret"), HTTPHeader(name: "User-Agent", value: "UA")])
        #expect(request.kind == .hls)
        #expect(request.source == .media)
        #expect(request.url == variant.url)
        #expect(request.referrer == page)
        #expect(request.fileName == "My_ Great_Video Title [1080p].ts")
        #expect(request.categoryID == CategoryClassifier.videosID)
        #expect(request.headers == [HTTPHeader(name: "User-Agent", value: "UA")])
        let json = try #require(request.mediaVariantJSON)
        let decoded = try JSONDecoder().decode(MediaVariant.self, from: Data(json.utf8))
        #expect(decoded == variant)
    }

    @Test("DASH, audio-only and direct variants")
    func otherKinds() throws {
        let dash = MediaVariant(id: "d", kind: .dash, url: URL(string: "https://cdn.example.com/m.mpd")!,
                                representationID: "v", audioRepresentationID: "a", height: 720,
                                outputExtension: "mp4", label: "720p")
        let candidate = MediaCandidate(url: dash.url, kind: .dash, pageURL: page, pageTitle: "Show")
        let r1 = try MediaDownloadRequestBuilder.makeRequest(candidate: candidate, variant: dash)
        #expect(r1.kind == .dash && r1.fileName == "Show [720p].mp4")

        let audio = MediaVariant(id: "a", kind: .dash, url: dash.url, audioRepresentationID: "a",
                                 outputExtension: "m4a", label: "Audio")
        let r2 = try MediaDownloadRequestBuilder.makeRequest(candidate: candidate, variant: audio)
        #expect(r2.fileName == "Show.m4a")
        #expect(r2.categoryID == CategoryClassifier.musicID)

        let direct = MediaVariant(id: "direct", kind: .directVideo, url: URL(string: "https://cdn.example.com/v/clip.mp4")!,
                                  outputExtension: "mp4", label: "Original")
        let untitled = MediaCandidate(url: direct.url, kind: .directVideo)
        let r3 = try MediaDownloadRequestBuilder.makeRequest(candidate: untitled, variant: direct)
        #expect(r3.kind == .http && r3.fileName == "clip.mp4" && r3.referrer == nil)
    }

    @Test("Hostile titles cannot escape the destination directory")
    func hostileTitle() throws {
        let variant = MediaVariant(id: "x", kind: .hls, url: URL(string: "https://cdn.example.com/x.m3u8")!,
                                   height: 480, outputExtension: "ts", label: "")
        let candidate = MediaCandidate(url: variant.url, kind: .hls, pageTitle: "../../.ssh/authorized_keys\u{202E}")
        let name = try MediaDownloadRequestBuilder.makeRequest(candidate: candidate, variant: variant).fileName ?? ""
        #expect(!name.contains("/"))
        #expect(!name.hasPrefix("."))
        #expect(name.hasSuffix("[480p].ts"))
        let long = MediaCandidate(url: variant.url, kind: .hls, pageTitle: String(repeating: "é", count: 400))
        let longName = try MediaDownloadRequestBuilder.makeRequest(candidate: long, variant: variant).fileName ?? ""
        #expect(longName.utf8.count <= 255)
        #expect(longName.hasSuffix("[480p].ts"))
    }

    @Test("Non-HTTP variant URLs are rejected")
    func scheme() throws {
        let variant = MediaVariant(id: "x", kind: .hls, url: URL(string: "file:///tmp/x.m3u8")!, outputExtension: "ts", label: "")
        #expect(throws: NexusError.self) {
            try MediaDownloadRequestBuilder.makeRequest(candidate: MediaCandidate(url: variant.url, kind: .hls), variant: variant)
        }
    }
}
