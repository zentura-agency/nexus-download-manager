import Foundation
import NexusCore
import Testing
@testable import NexusSiteMedia

/// Quality picker findings from the Build 86 review: resolution classes of letterboxed video,
/// original-language audio, silent pages, MP3 size, and Dailymotion's "@60" format IDs.
@Suite("Planner: review fixes (Build 86)")
struct PlannerReviewFixTests {
    static let ffmpeg = SitePlannerCapabilities(hasFFmpeg: true, preferCompatibleMP4: true, hasJSRuntime: true)
    static let page = URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!

    func plan(_ json: String, site: SiteKind = .youtube, page: URL = page) throws -> SiteMediaInfo {
        try SiteFormatPlanner.plan(json: Data(json.utf8), pageURL: page, site: site, capabilities: Self.ffmpeg)
    }

    @Test("Resolution class: letterboxed films by width, portrait by the short side, near sizes snap to the rung")
    func resolutionClasses() {
        let cases: [((Int, Int), Int)] = [
            ((1920, 804), 1080), ((2560, 1072), 1440), ((3840, 1608), 2160), ((1280, 534), 720),
            ((1920, 1080), 1080), ((1080, 1920), 1080), ((720, 1280), 720), ((1080, 1350), 1080),
            ((1440, 1080), 1080), ((1280, 716), 720), ((1918, 800), 1080), ((640, 640), 640), ((426, 240), 240),
        ]
        for ((w, h), expected) in cases {
            #expect(SiteFormatPlanner.resolutionClass(width: w, height: h) == expected, "\(w)×\(h)")
        }
    }

    @Test("A letterboxed YouTube film: 1920×804 is the 1080p row (H.264 MP4), 2560×1072 the 1440p row")
    func letterboxedLadder() throws {
        let info = try plan("""
        {"id":"w","title":"Wide","duration":100,"formats":[
         {"format_id":"140","ext":"m4a","protocol":"https","vcodec":"none","acodec":"mp4a.40.2","abr":129.5,"filesize":1600000},
         {"format_id":"137","ext":"mp4","protocol":"https","vcodec":"avc1.640028","acodec":"none","width":1920,"height":804,"tbr":2500,"filesize":30000000},
         {"format_id":"271","ext":"webm","protocol":"https","vcodec":"vp9","acodec":"none","width":2560,"height":1072,"tbr":6000,"filesize":70000000}
        ]}
        """)
        #expect(info.videoRows.map(\.label) == ["1440p", "1080p"])
        let p1080 = try #require(info.videoRows.first { $0.label == "1080p" })
        #expect(p1080.height == 1080, "so “Up to 1080p” picks it, not YouTube's 1440p VP9 stream")
        #expect(p1080.variant.outputExtension == "mp4")
        #expect(p1080.detail.contains("H.264"))
        // The selector still filters by the stream's real height.
        #expect(p1080.variant.fallbackSelector?.contains("[height<=804]") == true)
    }

    @Test("Several audio tracks: the original language, not a dub or the DRC variant, even at a lower bitrate")
    func originalLanguageAudio() throws {
        let info = try plan("""
        {"id":"d","title":"Dubbed","duration":60,"formats":[
         {"format_id":"140-0","ext":"m4a","protocol":"https","vcodec":"none","acodec":"mp4a.40.2","abr":129.6,"language":"es","language_preference":-1,"format_note":"Spanish, medium"},
         {"format_id":"140-drc","ext":"m4a","protocol":"https","vcodec":"none","acodec":"mp4a.40.2","abr":129.7,"language":"en","language_preference":10,"format_note":"English original (default), medium, DRC"},
         {"format_id":"140-1","ext":"m4a","protocol":"https","vcodec":"none","acodec":"mp4a.40.2","abr":129.4,"language":"en","language_preference":10,"format_note":"English original (default), medium"},
         {"format_id":"137","ext":"mp4","protocol":"https","vcodec":"avc1.640028","acodec":"none","width":1920,"height":1080,"tbr":2500}
        ]}
        """)
        let p1080 = try #require(info.videoRows.first { $0.label == "1080p" })
        #expect(p1080.variant.audioFormatID == "140-1")
        let m4a = try #require(info.audioRows.first { $0.id == "a-m4a" })
        #expect(m4a.variant.formatSelector?.hasPrefix("140-1/") == true)
    }

    @Test("The MP3 row's size follows the MP3's own bitrate (about 192 kbit/s), not the source track's")
    func mp3SizeEstimate() throws {
        let info = try plan("""
        {"id":"m","title":"Talk","duration":60,"formats":[
         {"format_id":"a","ext":"m4a","protocol":"https","vcodec":"none","acodec":"mp4a.40.2","abr":47,"filesize":352500},
         {"format_id":"v","ext":"mp4","protocol":"https","vcodec":"avc1.4d401f","acodec":"none","width":1280,"height":720,"tbr":1500}
        ]}
        """, site: .facebook, page: URL(string: "https://www.facebook.com/reel/1153342359184467")!)
        let mp3 = try #require(info.audioRows.first { $0.id == "a-mp3" })
        #expect(mp3.sizeBytes == 1_440_000)
        #expect(info.audioRows.first { $0.id == "a-m4a" }?.sizeBytes == 352_500, "the M4A is the source track itself")
    }

    @Test("Dailymotion 60 fps formats (\"hls-1080@60\") give selectors the argument builder accepts")
    func dailymotion60fps() throws {
        let page = URL(string: "https://www.dailymotion.com/video/x8abc12")!
        let info = try plan("""
        {"id":"x8abc12","title":"Sixty","duration":30,"formats":[
         {"format_id":"hls-1080@60","ext":"mp4","protocol":"m3u8_native","vcodec":"avc1.640032","acodec":"mp4a.40.2","width":1920,"height":1080,"fps":60,"tbr":5000},
         {"format_id":"http-1080@60","ext":"mp4","protocol":"https","vcodec":"avc1.640032","acodec":"mp4a.40.2","width":1920,"height":1080,"fps":60,"tbr":5000}
        ]}
        """, site: .dailymotion, page: page)
        let toolchain = SiteToolchain(ytDlp: URL(fileURLWithPath: "/T/y"), ytDlpVersion: "v",
                                      ffmpegDirectory: URL(fileURLWithPath: "/T/f"), runtimeDirectory: URL(fileURLWithPath: "/T/r"))
        let row = try #require(info.videoRows.first)
        #expect(row.variant.formatSelector?.contains("@60") == true)
        let args = try YtDlpArgumentBuilder.downloadArguments(pageURL: page, selection: row.variant,
                                                              workDirectory: URL(fileURLWithPath: "/T/w"), toolchain: toolchain)
        #expect(args.contains { $0.contains("1080@60") })
    }

    @Test("A silent clip has no audio rows (they would download the video and then fail)")
    func silentClipHasNoAudioRows() throws {
        let data = try Fixture.data("instagram_silent.json")
        for hasFFmpeg in [true, false] {
            let info = try SiteFormatPlanner.plan(json: data, pageURL: URL(string: "https://www.instagram.com/p/BQ0eAlwhDrw/")!,
                                                  site: .instagram,
                                                  capabilities: SitePlannerCapabilities(hasFFmpeg: hasFFmpeg, preferCompatibleMP4: true,
                                                                                        hasJSRuntime: true))
            #expect(info.audioRows.isEmpty, "ffmpeg: \(hasFFmpeg)")
            #expect(!info.videoRows.filter(\.isAvailable).isEmpty)
        }
    }
    @Test("Unnamed single files are listed once (the best); named ones (HD, SD) each keep their row")
    func singleFileRowsAreNotRepeated() throws {
        let info = try plan("""
        {"id":"ig","title":"Reel","duration":12,"formats":[
         {"format_id":"111","ext":"mp4","protocol":"https","vcodec":"none","acodec":"none"},
         {"format_id":"1001","ext":"mp4","protocol":"https"},
         {"format_id":"1002","ext":"mp4","protocol":"https"},
         {"format_id":"1003","ext":"mp4","protocol":"https"},
         {"format_id":"dash-720","ext":"mp4","protocol":"https","vcodec":"avc1.4d401f","acodec":"none","width":720,"height":1280,"tbr":900},
         {"format_id":"dash-a","ext":"m4a","protocol":"https","vcodec":"none","acodec":"mp4a.40.2","abr":128}
        ]}
        """, site: .instagram, page: URL(string: "https://www.instagram.com/reel/Chunk8-jurw/")!)
        #expect(info.videoRows.map(\.label) == ["720p", "Single file"])
        #expect(info.videoRows.last?.variant.videoFormatID == "1003", "the best (last listed by yt-dlp)")
        let fb = try SiteFormatPlanner.plan(json: try Fixture.data("facebook.json"),
                                            pageURL: URL(string: "https://www.facebook.com/reel/1153342359184467")!,
                                            site: .facebook, capabilities: Self.ffmpeg)
        #expect(fb.videoRows.map(\.label).filter { $0.contains("single file") } == ["HD (single file)", "SD (single file)"])
    }
}
