import Foundation
import Testing
@testable import NexusCore

@Suite("SitePageClassifier")
struct SitePageClassifierTests {
    func canonical(_ s: String) -> String? { SitePageClassifier.classify(s)?.canonicalURL.absoluteString }
    func site(_ s: String) -> SiteKind? { SitePageClassifier.classify(s)?.site }

    @Test("YouTube hosts and paths")
    func youtube() {
        let watch = "https://www.youtube.com/watch?v=BaW_jenozKc"
        #expect(canonical("https://www.youtube.com/watch?v=BaW_jenozKc&list=PL1&t=42s") == watch)
        #expect(canonical("https://youtube.com/watch?feature=share&v=BaW_jenozKc") == watch)
        #expect(canonical("https://m.youtube.com/watch?v=BaW_jenozKc") == watch)
        #expect(canonical("http://www.youtube.com/watch?v=BaW_jenozKc") == watch)
        #expect(canonical("https://youtu.be/BaW_jenozKc?si=abc") == watch)
        #expect(canonical("https://www.youtube.com/shorts/BaW_jenozKc") == "https://www.youtube.com/shorts/BaW_jenozKc")
        #expect(canonical("https://www.youtube.com/live/BaW_jenozKc?feature=share") == watch)
        #expect(canonical("https://www.youtube.com/embed/BaW_jenozKc") == watch)
        #expect(canonical("https://www.youtube-nocookie.com/embed/BaW_jenozKc") == watch)
        #expect(canonical("https://music.youtube.com/watch?v=BaW_jenozKc") == "https://music.youtube.com/watch?v=BaW_jenozKc")
        #expect(canonical("  https://WWW.YouTube.COM./watch?v=BaW_jenozKc  ") == watch)
        #expect(SitePageClassifier.classify(watch)?.mediaID == "BaW_jenozKc")
        for bad in ["https://www.youtube.com/", "https://www.youtube.com/watch", "https://www.youtube.com/watch?v=short",
                    "https://www.youtube.com/@channel", "https://www.youtube.com/playlist?list=PL1",
                    "https://youtu.be/", "https://youtu.be/BaW_jenozKc/extra", "https://www.youtube.com/watch?v=BaW_jenozK%21"] {
            #expect(SitePageClassifier.classify(bad) == nil, "\(bad)")
        }
    }

    @Test("Dailymotion hosts and paths")
    func dailymotion() {
        let c = "https://www.dailymotion.com/video/x8abc12"
        #expect(canonical("https://www.dailymotion.com/video/x8abc12") == c)
        #expect(canonical("https://dailymotion.com/video/x8abc12_some-title-slug") == c)
        #expect(canonical("https://dai.ly/x8abc12") == c)
        #expect(canonical("https://geo.dailymotion.com/player.html?video=x8abc12") == c)
        #expect(canonical("https://geo.dailymotion.com/player/xabcd.html?video=x8abc12") == c)
        #expect(canonical("https://www.dailymotion.com/embed/video/x8abc12") == c)
        #expect(site("https://www.dailymotion.com/user/someone") == nil)
        #expect(site("https://www.dailymotion.com/video/x$") == nil)
    }

    @Test("Facebook hosts and paths")
    func facebook() {
        #expect(canonical("https://www.facebook.com/watch/?v=1153342359184467") == "https://www.facebook.com/watch/?v=1153342359184467")
        #expect(canonical("https://www.facebook.com/watch?v=1153342359184467&ref=x") == "https://www.facebook.com/watch/?v=1153342359184467")
        #expect(canonical("https://m.facebook.com/reel/1153342359184467") == "https://www.facebook.com/reel/1153342359184467")
        #expect(canonical("https://www.facebook.com/NASA/videos/1153342359184467/") == "https://www.facebook.com/watch/?v=1153342359184467")
        #expect(canonical("https://www.facebook.com/NASA/videos/launch-day/1153342359184467") == "https://www.facebook.com/watch/?v=1153342359184467")
        #expect(canonical("https://web.facebook.com/videos/1153342359184467") == "https://www.facebook.com/watch/?v=1153342359184467")
        #expect(canonical("https://www.facebook.com/share/v/1AbCdEfGh/") == "https://www.facebook.com/share/v/1AbCdEfGh/")
        #expect(canonical("https://www.facebook.com/share/r/1AbCdEfGh") == "https://www.facebook.com/share/r/1AbCdEfGh/")
        #expect(canonical("https://fb.watch/abcDEF12/") == "https://fb.watch/abcDEF12/")
        #expect(canonical("https://www.facebook.com/video.php?v=1153342359184467") == "https://www.facebook.com/watch/?v=1153342359184467")
        for bad in ["https://www.facebook.com/", "https://www.facebook.com/NASA", "https://www.facebook.com/watch/?v=abc",
                    "https://www.facebook.com/groups/1/posts/2", "https://www.facebook.com/photo/?fbid=1"] {
            #expect(SitePageClassifier.classify(bad) == nil, "\(bad)")
        }
    }

    @Test("Instagram hosts and paths")
    func instagram() {
        #expect(canonical("https://www.instagram.com/p/C0abcDEF123/") == "https://www.instagram.com/p/C0abcDEF123/")
        #expect(canonical("https://instagram.com/reel/C0abcDEF123/?igsh=xyz") == "https://www.instagram.com/reel/C0abcDEF123/")
        #expect(canonical("https://www.instagram.com/reels/C0abcDEF123/") == "https://www.instagram.com/reel/C0abcDEF123/")
        #expect(canonical("https://www.instagram.com/tv/C0abcDEF123") == "https://www.instagram.com/tv/C0abcDEF123/")
        #expect(canonical("https://www.instagram.com/nasa/reel/C0abcDEF123/") == "https://www.instagram.com/reel/C0abcDEF123/")
        #expect(canonical("https://www.instagram.com/stories/nasa/3141592653589793238/") == "https://www.instagram.com/stories/nasa/3141592653589793238/")
        #expect(site("https://www.instagram.com/nasa/") == nil)
        #expect(site("https://www.instagram.com/explore/tags/space/") == nil)
    }

    @Test("X / Twitter hosts and paths")
    func x() {
        let c = "https://x.com/NASA/status/1712345678901234567"
        #expect(canonical("https://x.com/NASA/status/1712345678901234567") == c)
        #expect(canonical("https://twitter.com/NASA/status/1712345678901234567?s=20") == c)
        #expect(canonical("https://mobile.twitter.com/NASA/status/1712345678901234567") == c)
        // "/video/<n>" is kept so yt-dlp downloads that video of a multi-video post (review finding).
        #expect(canonical("https://x.com/NASA/status/1712345678901234567/video/2") == c + "/video/2")
        #expect(canonical(c + "/video/2") == c + "/video/2", "canonical URLs classify to themselves")
        #expect(canonical("https://x.com/NASA/status/1712345678901234567/photo/1") == c)
        #expect(canonical("https://x.com/i/status/1712345678901234567") == "https://x.com/i/status/1712345678901234567")
        #expect(canonical("https://twitter.com/i/web/status/1712345678901234567") == "https://x.com/i/status/1712345678901234567")
        #expect(canonical("https://x.com/i/spaces/1YqKDoLzVNjxV") == "https://x.com/i/spaces/1YqKDoLzVNjxV")
        for bad in ["https://x.com/NASA", "https://x.com/NASA/status/abc", "https://x.com/home",
                    "https://x.com/NASA/status/1712345678901234567/likes", "https://x.com/this_name_is_too_long_x/status/1712345678901234567"] {
            #expect(SitePageClassifier.classify(bad) == nil, "\(bad)")
        }
    }

    @Test("Lookalikes, userinfo, other schemes, odd ports and over-length input are rejected")
    func rejects() {
        let id = "BaW_jenozKc"
        for bad in [
            "https://youtube.com.evil.tld/watch?v=\(id)",
            "https://evil-youtube.com/watch?v=\(id)",
            "https://wwwyoutube.com/watch?v=\(id)",
            "https://www.youtube.co/watch?v=\(id)",
            "https://xn--yutube-wqf.com/watch?v=\(id)",
            "https://www.xn--youtube-y2a.com/watch?v=\(id)",
            "https://www.yоutube.com/watch?v=\(id)", // Cyrillic о
            "https://user@www.youtube.com/watch?v=\(id)",
            "https://user:pass@www.youtube.com/watch?v=\(id)",
            "https://www.youtube.com@evil.tld/watch?v=\(id)",
            "https://www.youtube.com:8443/watch?v=\(id)",
            "file:///www.youtube.com/watch?v=\(id)",
            "javascript:alert(1)//www.youtube.com/watch?v=\(id)",
            "ftp://www.youtube.com/watch?v=\(id)",
            "nexusdm://www.youtube.com/watch?v=\(id)",
            "//www.youtube.com/watch?v=\(id)",
            "www.youtube.com/watch?v=\(id)",
            "https://www.youtube.com/watch?v=\(id)\n--exec",
            "https://www.youtube.com/watch?v=\(id)&x=" + String(repeating: "a", count: 4100),
            "",
            "https://192.168.1.1/watch?v=\(id)",
            "https://x.com.evil.tld/NASA/status/1712345678901234567",
            "https://instagram.com.evil/p/C0abcDEF123/",
            "https://notfacebook.com/watch/?v=1153342359184467",
        ] {
            #expect(SitePageClassifier.classify(bad) == nil, "\(bad.prefix(80))")
        }
        #expect(SitePageClassifier.site(forHost: "YOUTU.BE.") == .youtube)
        #expect(SitePageClassifier.site(forHost: "youtube.com.evil.tld") == nil)
        #expect(SitePageClassifier.isSitePage(URL(string: "https://www.youtube.com/watch?v=\(id)")!))
    }

    @Test("The app and the browser extension classify the same addresses the same way (shared table)")
    func sharedTableWithTheExtension() throws {
        struct Table: Decodable {
            struct Case: Decodable { let url: String; let site: String?; let canonical: String? }
            let cases: [Case]
        }
        // BrowserExtensions/tests/site-video-urls.json, also checked by policy.test.mjs.
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("BrowserExtensions/tests/site-video-urls.json")
        let table = try JSONDecoder().decode(Table.self, from: Data(contentsOf: file))
        #expect(table.cases.count >= 50)
        for c in table.cases {
            let match = SitePageClassifier.classify(c.url)
            if let site = c.site {
                #expect(match?.site.displayName == site, "\(c.url)")
                #expect(match?.canonicalURL.absoluteString == c.canonical, "\(c.url)")
            } else {
                #expect(match == nil, "\(c.url)")
            }
        }
    }

    @Test("A supported site's address that isn't one video (channel, profile, playlist, home) is told apart")
    func notASingleVideo() {
        for (raw, site) in [("https://www.youtube.com/@NASA", SiteKind.youtube), ("https://www.youtube.com/playlist?list=PL0", .youtube),
                            ("https://www.youtube.com/", .youtube), ("https://x.com/NASA", .x), ("https://www.instagram.com/nasa/", .instagram),
                            ("https://www.facebook.com/NASA", .facebook), ("https://www.dailymotion.com/", .dailymotion)] {
            #expect(SitePageClassifier.siteWithoutSingleVideo(URL(string: raw)!) == site, "\(raw)")
        }
        for raw in ["https://www.youtube.com/watch?v=jNQXAC9IVRw", "https://x.com/NASA/status/1650000000000000000",
                    "https://example.com/article", "https://youtube.com.evil.example/@x", "ftp://www.youtube.com/x"] {
            #expect(SitePageClassifier.siteWithoutSingleVideo(URL(string: raw)!) == nil, "\(raw)")
        }
    }

    @Test("Tool status: complete only when every tool the settings manage is installed")
    func toolCompleteness() {
        let onlyYtDlp = SiteToolsStatus(tools: [SiteToolStatus(tool: .ytDlp, isInstalled: true)])
        #expect(onlyYtDlp.isReady && !onlyYtDlp.isComplete)
        #expect(onlyYtDlp.missing == [.deno, .ffmpeg])
        let unmanaged = SiteToolsStatus(tools: [SiteToolStatus(tool: .ytDlp, isInstalled: true)], managed: [.ytDlp])
        #expect(unmanaged.isComplete)
        let none = SiteToolsStatus(tools: [])
        #expect(!none.isReady && !none.isComplete)
    }

    @Test("Every named site has cookie domains with a leading dot (other sites never get a session)")
    func cookieDomains() {
        #expect(SiteKind.web.cookieDomains.isEmpty)
        for site in SiteKind.named {
            #expect(!site.cookieDomains.isEmpty)
            #expect(site.cookieDomains.allSatisfy { $0.hasPrefix(".") })
        }
        #expect(SiteKind.x.cookieDomains == [".x.com", ".twitter.com"])
    }
}

@Suite("Site video settings and selections")
struct SiteVideoModelTests {
    @Test("Defaults follow the approved decisions")
    func defaults() {
        let s = SiteVideoSettings()
        #expect(!s.enabled)
        #expect(s.channel == .stable)
        #expect(s.autoUpdate && s.autoEscalateToNightly)
        #expect(s.jsRuntime == .managedDeno)
        #expect(s.ffmpegSource == .managed)
        #expect(s.defaultVideoQuality == .p1080)
        #expect(s.preferCompatibleMP4)
        #expect(s.cookiesMode == .askOnLoginErrors)
        #expect(s.maxConcurrentSiteJobs == 2)
        #expect(!s.allowBrowserCookieStore)
        #expect(AppSettings().siteVideo == s)
    }

    @Test("Tolerant decoding: missing section, unknown values, unknown sites, wrong types")
    func tolerant() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"general":{"theme":"dark"}}"#.utf8))
        #expect(old.siteVideo == SiteVideoSettings())
        let json = #"{"channel":"beta","enabled":true,"cookiesMode":"always","cookieSites":["youtube","myspace","x"],"maxConcurrentSiteJobs":"nine","jsRuntime":{"systemNode":{"path":"/opt/homebrew/bin/node"}},"future":1}"#
        let s = try JSONDecoder().decode(SiteVideoSettings.self, from: Data(json.utf8))
        #expect(s.channel == .stable)
        #expect(s.enabled)
        #expect(s.cookiesMode == .always)
        #expect(s.cookieSites == [.youtube, .x])
        #expect(s.maxConcurrentSiteJobs == 2)
        #expect(s.jsRuntime == .systemNode(path: "/opt/homebrew/bin/node"))
        var round = s
        round.lastUpdateCheck = Date(timeIntervalSinceReferenceDate: 1000)
        round.customYtDlpPath = "/opt/homebrew/bin/yt-dlp"
        let back = try JSONDecoder().decode(SiteVideoSettings.self, from: try JSONEncoder().encode(round))
        #expect(back == round)
        var big = AppSettings()
        big.siteVideo.maxConcurrentSiteJobs = 99
        #expect(big.sanitized().siteVideo.maxConcurrentSiteJobs == 4)
    }

    @Test("Old media variants decode unchanged; site fields round-trip")
    func variants() throws {
        let old = #"{"id":"v1","kind":"hls","url":"https://cdn.example/a.m3u8","height":720,"outputExtension":"mp4","label":"720p"}"#
        let v = try JSONDecoder().decode(MediaVariant.self, from: Data(old.utf8))
        #expect(v.kind == .hls && v.height == 720 && v.formatSelector == nil && v.mux == nil && v.pageURL == nil)
        // nil site fields are not written, so old builds can still read new rows of old kinds.
        let encoded = String(decoding: try JSONEncoder().encode(v), as: UTF8.self)
        #expect(!encoded.contains("formatSelector") && !encoded.contains("mux"))
        let page = URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!
        let site = MediaVariant(id: "v-1080", kind: .sitePage, url: page, outputExtension: "mp4", label: "1080p",
                                pageURL: page, extractorKey: "Youtube", formatSelector: "137+140/bv*+ba",
                                fallbackSelector: "bv*+ba", videoFormatID: "137", audioFormatID: "140", mux: .ffmpeg,
                                audioOnly: false, audioConvert: nil, mergeFormat: "mp4", engineVersion: "2026.10.26",
                                playlistIndex: 2)
        let encodedSite = try JSONEncoder().encode(site)
        let decodedSite = try JSONDecoder().decode(MediaVariant.self, from: encodedSite)
        #expect(decodedSite == site)
        #expect(DownloadKind(rawValue: "site") == .site)
        #expect(MediaKind(rawValue: "sitePage") == .sitePage)
    }

    @Test("Site errors carry their plain message; only rate limits and network errors are retryable")
    func errors() {
        let e = NexusError.siteMedia(.botCheck, "YouTube wants to confirm you're not a bot.")
        #expect(e.localizedDescription == "YouTube wants to confirm you're not a bot.")
        #expect(!e.isRetryable)
        #expect(NexusError.siteMedia(.network, "x").isRetryable)
        #expect(NexusError.siteMedia(.rateLimited, "x").isRetryable)
    }

    @Test("Tool folders live under the data root and are created private")
    func paths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nx-core-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        #expect(paths.toolsDirectory == root.appendingPathComponent("Tools", isDirectory: true))
        #expect(paths.toolsRuntimeDirectory == root.appendingPathComponent("ToolsRuntime", isDirectory: true))
        try paths.createDirectories()
        for dir in [paths.toolsDirectory, paths.toolsRuntimeDirectory] {
            let mode = (try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue
            #expect(mode == 0o700)
        }
    }
}
