import Foundation
import NexusCore
import Testing
@testable import NexusSiteMedia

@Suite("SiteFormatPlanner")
struct SiteFormatPlannerTests {
    static let withFFmpeg = SitePlannerCapabilities(hasFFmpeg: true, preferCompatibleMP4: true, hasJSRuntime: true)
    static let compatible = SitePlannerCapabilities(hasFFmpeg: false, preferCompatibleMP4: true, hasJSRuntime: true)

    func plan(_ fixture: String, site: SiteKind, _ caps: SitePlannerCapabilities,
              page: String = "https://www.youtube.com/watch?v=BaW_jenozKc") throws -> SiteMediaInfo {
        try SiteFormatPlanner.plan(json: try Fixture.data(fixture), pageURL: URL(string: page)!, site: site,
                                   capabilities: caps, engineVersion: "2026.10.26")
    }

    func row(_ info: SiteMediaInfo, _ label: String) -> SiteFormatRow? {
        (info.videoRows + info.audioRows).first { $0.label == label || $0.id == label }
    }

    @Test("YouTube with ffmpeg: H.264+M4A up to 1080p, VP9 WebM above; storyboard and DRM formats dropped")
    func youtubeFFmpeg() throws {
        let info = try plan("youtube.json", site: .youtube, Self.withFFmpeg)
        #expect(info.title == "youtube-dl test video \"'/\\ä↭𝕐")
        #expect(info.extractorKey == "Youtube")
        #expect(info.durationSeconds == 10)
        #expect(!info.isProtected && !info.isLive)
        #expect(info.videoRows.map(\.label) == ["2160p", "1440p", "1080p", "720p", "360p", "144p"])
        let p1080 = try #require(row(info, "1080p"))
        #expect(p1080.variant.formatSelector == "137+140/bv[height<=1080][vcodec^=avc1]+ba[ext=m4a]/b[height<=1080][ext=mp4]")
        // Video-only `bv`, never `bv*` (which can match a progressive format and skip the merge).
        #expect(!(p1080.variant.formatSelector ?? "").contains("bv*"))
        #expect(p1080.variant.fallbackSelector == "bv[height<=1080][vcodec^=avc1]+ba[ext=m4a]/b[height<=1080][ext=mp4]")
        #expect(p1080.variant.mux == .ffmpeg)
        #expect(p1080.variant.mergeFormat == "mp4")
        #expect(p1080.variant.outputExtension == "mp4")
        #expect(p1080.detail == "MP4 · H.264")
        #expect(p1080.sizeBytes == 3_161_000)
        #expect(p1080.variant.kind == .sitePage)
        #expect(p1080.variant.pageURL?.absoluteString == "https://www.youtube.com/watch?v=BaW_jenozKc")
        #expect(p1080.variant.engineVersion == "2026.10.26")
        let p2160 = try #require(row(info, "2160p"))
        #expect(p2160.variant.formatSelector?.hasPrefix("313+251/") == true)
        #expect(p2160.variant.mergeFormat == "webm")
        #expect(p2160.detail == "WebM · VP9")
        #expect(p2160.isAvailable)
        let p360 = try #require(row(info, "360p"))
        #expect(p360.variant.formatSelector?.hasPrefix("134+140/") == true)
        // The DRM ("maybe") HLS 1080p and the storyboard never appear in any selector.
        for r in info.videoRows + info.audioRows {
            #expect(!(r.variant.formatSelector ?? "").contains("616"))
            #expect(!(r.variant.formatSelector ?? "").contains("sb0"))
        }
        #expect(info.audioRows.map(\.id) == ["a-m4a", "a-mp3", "a-opus"])
        #expect(info.audioRows.allSatisfy { $0.isAvailable })
        let m4a = try #require(row(info, "a-m4a"))
        #expect(m4a.label == "M4A (AAC ~130k)")
        #expect(m4a.variant.formatSelector == "140/ba[ext=m4a]")
        #expect(m4a.variant.audioConvert == nil)
        #expect(m4a.variant.audioOnly == true)
        #expect(row(info, "a-mp3")?.variant.audioConvert == "mp3")
        #expect(row(info, "a-opus")?.variant.formatSelector == "251/ba[acodec^=opus]")
    }

    @Test("YouTube without ffmpeg: comma download + AVFoundation, muxed 360p, >1080p and MP3/Opus greyed")
    func youtubeCompatible() throws {
        let info = try plan("youtube.json", site: .youtube, Self.compatible)
        let p1080 = try #require(row(info, "1080p"))
        #expect(p1080.isAvailable)
        #expect(p1080.variant.mux == .avfoundation)
        #expect(p1080.variant.formatSelector == "137/bv[height<=1080][ext=mp4][vcodec^=avc1],140/ba[ext=m4a]")
        #expect(p1080.variant.mergeFormat == nil)
        #expect(p1080.variant.videoFormatID == "137")
        #expect(p1080.variant.audioFormatID == "140")
        let p360 = try #require(row(info, "360p"))
        #expect(p360.variant.formatSelector == "18/b[height<=360]")
        #expect(p360.variant.mux == SiteMuxMode.none)
        for label in ["2160p", "1440p"] {
            let r = try #require(row(info, label))
            #expect(!r.isAvailable)
            #expect(r.unavailableReason == "Needs ffmpeg")
        }
        #expect(row(info, "a-m4a")?.isAvailable == true)
        #expect(row(info, "a-mp3")?.isAvailable == false)
        #expect(row(info, "a-opus")?.isAvailable == false)
        #expect(info.notices.contains("Some choices need the ffmpeg component."))
    }

    @Test("Without a JS runtime YouTube shows the install hint")
    func youtubeNoJS() throws {
        let info = try plan("youtube.json", site: .youtube,
                            SitePlannerCapabilities(hasFFmpeg: true, preferCompatibleMP4: true, hasJSRuntime: false))
        #expect(info.notices.contains("Install the JavaScript component for full YouTube quality."))
    }

    @Test("Not preferring MP4 picks the highest bitrate at each height")
    func youtubeBestCodec() throws {
        let info = try plan("youtube.json", site: .youtube,
                            SitePlannerCapabilities(hasFFmpeg: true, preferCompatibleMP4: false, hasJSRuntime: true))
        // At 1080p the HLS muxed stream (4500k) beats DASH H.264 (2400k + 130k).
        #expect(row(info, "1080p")?.variant.formatSelector?.hasPrefix("96/") == true)
    }

    @Test("All formats DRM-protected → protected state, no rows")
    func drm() throws {
        let info = try plan("youtube_drm.json", site: .youtube, Self.withFFmpeg)
        #expect(info.isProtected)
        #expect(info.videoRows.isEmpty && info.audioRows.isEmpty)
    }

    @Test("Live streams are reported as live, not planned")
    func live() throws {
        let info = try plan("youtube_live.json", site: .youtube, Self.withFFmpeg)
        #expect(info.isLive)
        #expect(info.videoRows.isEmpty)
    }

    @Test("Dailymotion: progressive http-* preferred; HLS-only 1080p is a TS file without ffmpeg")
    func dailymotion() throws {
        let page = "https://www.dailymotion.com/video/x8abc12"
        let compatible = try plan("dailymotion.json", site: .dailymotion, Self.compatible, page: page)
        #expect(compatible.videoRows.map(\.label) == ["1080p", "720p", "360p"])
        let ts = try #require(row(compatible, "1080p"))
        #expect(ts.isAvailable)
        #expect(ts.variant.outputExtension == "ts")
        #expect(ts.detail.hasPrefix("TS file"))
        #expect(ts.variant.formatSelector == "hls-1080/b[height<=1080]")
        #expect(row(compatible, "720p")?.variant.formatSelector == "http-720/b[height<=720]")
        #expect(row(compatible, "360p")?.variant.formatSelector == "http-380/b[height<=360]")
        // No audio-only formats: M4A needs conversion → greyed without ffmpeg.
        #expect(row(compatible, "a-m4a")?.isAvailable == false)
        #expect(row(compatible, "a-opus") == nil)

        let ffmpeg = try plan("dailymotion.json", site: .dailymotion, Self.withFFmpeg, page: page)
        let mp4 = try #require(row(ffmpeg, "1080p"))
        #expect(mp4.variant.outputExtension == "mp4")
        #expect(row(ffmpeg, "720p")?.variant.formatSelector?.hasPrefix("http-720/") == true)
        #expect(row(ffmpeg, "a-m4a")?.variant.audioConvert == "m4a")
        #expect(row(ffmpeg, "a-m4a")?.isAvailable == true)
    }

    @Test("Facebook reel: portrait DASH labelled by the short side, split M4A without ffmpeg")
    func facebook() throws {
        let info = try plan("facebook.json", site: .facebook, Self.compatible,
                            page: "https://www.facebook.com/reel/1153342359184467")
        // Live finding: the "sd"/"hd" complete files report no resolution; they get their own rows
        // (they need no ffmpeg), after the numbered ones.
        #expect(info.videoRows.map(\.label) == ["720p", "540p", "HD (single file)", "SD (single file)"])
        let hd = try #require(info.videoRows.first { $0.label == "HD (single file)" })
        #expect(hd.isAvailable)
        #expect(hd.variant.mux == SiteMuxMode.none)
        #expect(hd.variant.formatSelector?.hasPrefix("hd/") == true)
        #expect(Set(info.videoRows.map(\.id)).count == info.videoRows.count, "row ids are unique")
        let p720 = try #require(row(info, "720p"))
        #expect(p720.variant.mux == .avfoundation)
        #expect(p720.variant.formatSelector == "1153342359184467v-720/bv[height<=1280][ext=mp4][vcodec^=avc1],1153342359184467a/ba[ext=m4a]")
        #expect(p720.variant.height == 1280)
        #expect(row(info, "a-m4a")?.variant.formatSelector == "1153342359184467a/ba[ext=m4a]")
    }

    @Test("Instagram carousel: first item with media, its 1-based index, and the count of the rest")
    func instagramCarousel() throws {
        let info = try plan("instagram.json", site: .instagram, Self.withFFmpeg,
                            page: "https://www.instagram.com/p/C0carousel1/")
        #expect(info.title == "Video 1 by nasa")
        #expect(info.additionalItemCount == 2)
        #expect(info.notices.contains("2 more items in this post, coming soon."))
        let best = try #require(info.videoRows.first)
        #expect(best.label == "1080p")
        #expect(best.variant.playlistIndex == 2)
        #expect(best.variant.formatSelector?.hasPrefix("dash-1-1080v+dash-1-audio/") == true)
        #expect(info.audioRows.allSatisfy { $0.variant.playlistIndex == 2 })
    }

    @Test("Carousel: the item's position counts a place the engine lists as empty (null), as --playlist-items does")
    func carouselPositionCountsEmptyPlaces() throws {
        let json = """
        {"_type":"playlist","id":"C0carousel1","title":"Post by nasa","entries":[
         null,
         {"id":"v2","title":"Video 2 by nasa","duration":12,"formats":[
          {"format_id":"18","ext":"mp4","protocol":"https","vcodec":"avc1.42001E","acodec":"mp4a.40.2","width":640,"height":360,"tbr":500,"url":"https://cdn.example.com/18.mp4"}
         ]}
        ]}
        """
        let info = try SiteFormatPlanner.plan(json: Data(json.utf8), pageURL: URL(string: "https://www.instagram.com/p/C0carousel1/")!,
                                              site: .instagram, capabilities: Self.withFFmpeg, engineVersion: "2026.10.26")
        #expect(info.title == "Video 2 by nasa")
        let best = try #require(info.videoRows.first)
        #expect(best.variant.playlistIndex == 2, "--playlist-items 1 is the empty place")
        #expect(info.audioRows.allSatisfy { $0.variant.playlistIndex == 2 })
        #expect(info.additionalItemCount == 0, "an empty place isn't offered as another item")
    }

    @Test("X: progressive MP4 without ffmpeg, HLS video+audio merged with ffmpeg")
    func twitter() throws {
        let page = "https://x.com/NASA/status/1712345678901234567"
        let compatible = try plan("twitter.json", site: .x, Self.compatible, page: page)
        #expect(compatible.videoRows.map(\.label) == ["720p", "360p", "270p"])
        #expect(row(compatible, "720p")?.variant.formatSelector == "http-2176/b[height<=720]")
        #expect(row(compatible, "720p")?.isAvailable == true)
        #expect(row(compatible, "a-m4a")?.isAvailable == false) // only HLS audio

        let ffmpeg = try plan("twitter.json", site: .x, Self.withFFmpeg, page: page)
        let p720 = try #require(row(ffmpeg, "720p"))
        #expect(p720.variant.formatSelector?.hasPrefix("hls-2176+hls-audio-128000-Audio/") == true)
        #expect(p720.variant.mergeFormat == "mp4")
        #expect(row(ffmpeg, "a-m4a")?.variant.formatSelector == "hls-audio-128000-Audio/ba[ext=m4a]")
    }

    @Test("Every fixture × mode produces selectors the argument builder accepts")
    func selectorsAreSafe() throws {
        let pages: [(String, SiteKind, String)] = [
            ("youtube.json", .youtube, "https://www.youtube.com/watch?v=BaW_jenozKc"),
            ("dailymotion.json", .dailymotion, "https://www.dailymotion.com/video/x8abc12"),
            ("facebook.json", .facebook, "https://www.facebook.com/reel/1153342359184467"),
            ("instagram.json", .instagram, "https://www.instagram.com/p/C0carousel1/"),
            ("twitter.json", .x, "https://x.com/NASA/status/1712345678901234567"),
        ]
        let toolchain = SiteToolchain(ytDlp: URL(fileURLWithPath: "/T/y"), ytDlpVersion: "v",
                                      ffmpegDirectory: URL(fileURLWithPath: "/T/f"), runtimeDirectory: URL(fileURLWithPath: "/T/r"))
        for (fixture, site, page) in pages {
            for caps in [Self.withFFmpeg, Self.compatible] {
                let info = try plan(fixture, site: site, caps, page: page)
                #expect(!info.videoRows.isEmpty, "\(fixture)")
                for r in info.videoRows + info.audioRows {
                    _ = try YtDlpArgumentBuilder.downloadArguments(
                        pageURL: URL(string: page)!, selection: r.variant, workDirectory: URL(fileURLWithPath: "/T/w"),
                        toolchain: toolchain)
                    // Stored selections survive a JSON round trip unchanged.
                    let data = try JSONEncoder().encode(r.variant)
                    let decoded = try JSONDecoder().decode(MediaVariant.self, from: data)
                    #expect(decoded == r.variant)
                }
            }
        }
    }

    @Test("Unreadable output and empty format lists are plain errors")
    func errors() {
        let page = URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!
        #expect(throws: NexusError.self) {
            _ = try SiteFormatPlanner.plan(json: Data("not json".utf8), pageURL: page, site: .youtube, capabilities: Self.withFFmpeg)
        }
        #expect(throws: NexusError.siteMedia(.noFormats, "YouTube returned no downloadable formats for this video right now.")) {
            _ = try SiteFormatPlanner.plan(json: Data(#"{"id":"a","formats":[{"format_id":"sb0","ext":"mhtml","protocol":"mhtml","vcodec":"none","acodec":"none"}]}"#.utf8),
                                           pageURL: page, site: .youtube, capabilities: Self.withFFmpeg)
        }
        // Unknown protocols (e.g. a future SABR protocol) are dropped.
        #expect(throws: NexusError.self) {
            _ = try SiteFormatPlanner.plan(json: Data(#"{"formats":[{"format_id":"x","ext":"mp4","protocol":"sabr","vcodec":"avc1","acodec":"mp4a","height":720}]}"#.utf8),
                                           pageURL: page, site: .youtube, capabilities: Self.withFFmpeg)
        }
    }
}

@Suite("Planner: silent videos (live finding)")
struct SilentVideoPlannerTests {
    @Test func silentClipsAreOfferedWithoutSound() throws {
        let data = try Fixture.data("instagram_silent.json")
        for hasFFmpeg in [true, false] {
            let info = try SiteFormatPlanner.plan(json: data, pageURL: URL(string: "https://www.instagram.com/p/BQ0eAlwhDrw/")!,
                                                  site: .instagram,
                                                  capabilities: SitePlannerCapabilities(hasFFmpeg: hasFFmpeg, preferCompatibleMP4: true,
                                                                                        hasJSRuntime: true))
            let available = info.videoRows.filter(\.isAvailable)
            #expect(!available.isEmpty, "ffmpeg: \(hasFFmpeg)")
            #expect(available.allSatisfy { $0.detail.contains("no sound") })
            #expect(available.allSatisfy { $0.variant.mux == SiteMuxMode.none && $0.variant.audioFormatID == nil })
        }
    }
}
