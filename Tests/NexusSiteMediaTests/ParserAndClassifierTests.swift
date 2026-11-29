import Foundation
import NexusCore
import Testing
@testable import NexusSiteMedia

@Suite("ProgressLineParser")
struct ProgressLineParserTests {
    @Test("NXP fields, NA and empty values")
    func progressFields() throws {
        let line = "NXP|137|downloading|1048576|4194304|NA|524288.5|6|3|12"
        guard case .progress(let p)? = ProgressLineParser.parse(line) else { Issue.record("not parsed"); return }
        #expect(p.formatID == "137")
        #expect(p.status == "downloading")
        #expect(p.downloadedBytes == 1_048_576)
        #expect(p.totalBytes == 4_194_304)
        #expect(p.totalBytesEstimate == nil)
        #expect(p.speed == 524_288.5)
        #expect(p.eta == 6)
        #expect(p.fragmentIndex == 3)
        #expect(p.fragmentCount == 12)

        guard case .progress(let empty)? = ProgressLineParser.parse("NXP||||||||NA|") else { Issue.record("not parsed"); return }
        #expect(empty == SiteDownloadProgress())
        guard case .progress(let floats)? = ProgressLineParser.parse("NXP|hls-720|downloading|1000.0|NA|2048.7|NA|NA|NA|NA") else {
            Issue.record("not parsed"); return
        }
        #expect(floats.downloadedBytes == 1000)
        #expect(floats.totalBytesEstimate == 2048)
    }

    @Test("Partial, malformed, foreign and oversized lines are ignored")
    func ignored() {
        for line in ["", "NXP|137|downloading", "NXP|a|b|c|d|e|f|g|h|i|j", "[download]  42.0% of 10MiB",
                     "WARNING: something", "NXPX|1|2", "NXF|not-json", "NXF|\"\"", "nxp|137|downloading|1|2|3|4|5|6|7",
                     "NXP|137|downloading|-5|10|NA|NA|NA|NA|NA" + String(repeating: "x", count: 70_000)] {
            let parsed = ProgressLineParser.parse(line)
            if case .progress(let p)? = parsed { #expect(p.downloadedBytes == nil, "\(line.prefix(40))") } else {
                #expect(parsed == nil, "\(line.prefix(40))")
            }
        }
        // Negative numbers are not sizes.
        if case .progress(let p)? = ProgressLineParser.parse("NXP|137|downloading|-5|10|NA|NA|NA|NA|NA") {
            #expect(p.downloadedBytes == nil)
        }
    }

    @Test("NXPP and NXF (JSON string paths, spaces and unicode)")
    func postprocessAndFinalPath() {
        #expect(ProgressLineParser.parse("NXPP|started|Merger") == .postprocess(status: "started", processor: "Merger"))
        #expect(ProgressLineParser.parse("NXPP|finished|NA") == .postprocess(status: "finished", processor: nil))
        #expect(ProgressLineParser.parse(#"NXF|"/tmp/a b/nexus.137+140.mp4""#) == .finalPath("/tmp/a b/nexus.137+140.mp4"))
        #expect(ProgressLineParser.parse(#"NXF|"/tmp/ä\"q.mp4""#) == .finalPath("/tmp/ä\"q.mp4"))
        #expect(ProgressLineParser.parse(#"NXF|"/tmp/x\u0000y""#) == nil)
    }

    @Test("Aggregation over two formats uses live totals, never goes backwards")
    func aggregation() {
        var agg = SiteProgressAggregator(expectedFormats: 2, estimatedTotal: 1000)
        agg.update(SiteDownloadProgress(formatID: "137", status: "downloading", downloadedBytes: 100, totalBytes: 800))
        #expect(agg.done == 100)
        #expect(agg.total == 1000) // audio not seen yet: the estimate holds
        agg.update(SiteDownloadProgress(formatID: "137", status: "downloading", downloadedBytes: 50))
        #expect(agg.done == 100)
        agg.update(SiteDownloadProgress(formatID: "137", status: "finished", downloadedBytes: 800, totalBytes: 800))
        agg.update(SiteDownloadProgress(formatID: "140", status: "downloading", downloadedBytes: 10, totalBytesEstimate: 300))
        #expect(agg.done == 810)
        #expect(agg.total == 1100)
        agg.update(SiteDownloadProgress(formatID: "140", status: "finished", downloadedBytes: 290))
        #expect(agg.done == 1090)
        #expect(agg.total == 1090)

        var unknown = SiteProgressAggregator(expectedFormats: 1, estimatedTotal: nil)
        unknown.update(SiteDownloadProgress(formatID: "hls-1080", downloadedBytes: 5, fragmentIndex: 1, fragmentCount: 9))
        #expect(unknown.total == nil)
    }

    @Test("Resume: a track finished in an earlier run counts as done (no jump back)")
    func resumedTrackCountsAsDone() {
        var agg = SiteProgressAggregator(expectedFormats: 2, estimatedTotal: 1_100)
        // Video finished before the pause: yt-dlp reports it as finished with only its size.
        agg.update(SiteDownloadProgress(formatID: "137", status: "finished", downloadedBytes: nil, totalBytes: 1_000))
        agg.update(SiteDownloadProgress(formatID: "140", status: "downloading", downloadedBytes: 40, totalBytes: 100))
        #expect(agg.done == 1_040)
        #expect(agg.total == 1_100)
    }
}

@Suite("StderrClassifier")
struct StderrClassifierTests {
    func kind(_ stderr: String, exit: Int32? = 1, site: SiteKind? = .youtube) -> SiteFailureKind {
        StderrClassifier.classify(stderr: stderr, exitCode: exit, site: site).kind
    }

    @Test("Every signature of the table, with straight and curly apostrophes")
    func table() {
        let cases: [(String, SiteFailureKind)] = [
            ("ERROR: [youtube] abc: Unable to extract initial player response; please report this issue on  https://github.com/yt-dlp/yt-dlp/issues?q= , filling out the appropriate issue template. Confirm you are on the latest version using  yt-dlp -U", .siteChanged),
            ("ERROR: [youtube] abc: nsig extraction failed: You may experience throttling", .siteChanged),
            ("ERROR: [youtube] abc: Signature extraction failed: Some formats may be missing", .siteChanged),
            ("ERROR: [facebook] 123: Cannot parse data; please report this issue", .siteChanged),
            ("ERROR: [youtube] abc: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies", .botCheck),
            ("ERROR: [youtube] abc: Sign in to confirm you\u{2019}re not a bot. Use --cookies", .botCheck),
            ("ERROR: [youtube] abc: Sign in to confirm your age. This video may be inappropriate for some users.", .loginRequired),
            ("ERROR: [twitter] 1: NSFW tweet requires authentication", .loginRequired),
            ("ERROR: [Instagram] C0: Requested content is not available, rate-limit reached or login required", .loginRequired),
            ("ERROR: [youtube] abc: Join this channel to get access to members-only content like this video", .noAccess),
            ("ERROR: [youtube] abc: This video is available to this channel\u{2019}s members on level: Member", .noAccess),
            ("ERROR: [youtube] abc: Private video. Sign in if you've been granted access to this video", .noAccess),
            ("ERROR: [youtube] abc: This video is DRM protected", .drm),
            ("ERROR: [youtube] abc: The uploader has not made this video available in your country", .geo),
            ("ERROR: [dailymotion] x8: Video unavailable (DM007): geo restriction", .geo),
            ("ERROR: Unsupported URL: https://example.com/", .unsupported),
            ("ERROR: unable to download video data: HTTP Error 403: Forbidden", .forbidden),
            ("ERROR: [twitter] 1: Unable to download JSON metadata: HTTP Error 429: Too Many Requests", .rateLimited),
            ("ERROR: Postprocessing: ffprobe and ffmpeg not found. Please install or provide the path using --ffmpeg-location", .needsFFmpeg),
            ("ERROR: You have requested merging of multiple formats but ffmpeg is not installed. Aborting due to --abort-on-error", .needsFFmpeg),
            ("ERROR: [youtube] abc: No supported JavaScript runtime could be found", .needsJSRuntime),
            ("ERROR: [youtube] abc: Requested format is not available. Use --list-formats for a list of available formats", .noFormats),
            ("ERROR: [youtube] abc: Only images are available for download. use --list-formats to see them", .noFormats),
            ("ERROR: [youtube] abc: This live event will begin in 3 hours.", .live),
            ("ERROR: [youtube] abc: Unable to download API page: <urlopen error [Errno 60] Operation timed out>", .network),
            ("ERROR: [dailymotion] x2iuewm: Not found.", .unavailable),
            ("ERROR: [youtube] aaaaaaaaaaa: Video unavailable. This video is unavailable", .unavailable),
            ("ERROR: something nobody has seen before", .unknown),
        ]
        for (stderr, expected) in cases {
            #expect(kind(stderr) == expected, "\(stderr.prefix(60))")
        }
    }

    @Test("ERROR lines win over warnings; exit 2 is an internal error; DRM maps to protectedContent")
    func precedence() {
        let mixed = """
        WARNING: [youtube] abc: nsig extraction failed: Some formats may be missing
        WARNING: [youtube] Sign in to confirm your age
        ERROR: [youtube] abc: Requested format is not available
        """
        #expect(kind(mixed) == .noFormats)
        #expect(kind("ERROR: anything", exit: 2) == .internalError)
        let drm = StderrClassifier.classify(stderr: "ERROR: This video is DRM protected", exitCode: 1, site: .youtube)
        #expect(drm.error == .protectedContent("this video uses DRM"))
        let login = StderrClassifier.classify(stderr: "ERROR: [Instagram] x: login required", exitCode: 1, site: .instagram)
        #expect(login.message == "Instagram requires you to be signed in to view this.")
        #expect(login.error == .siteMedia(.loginRequired, login.message))
        #expect(NexusError.siteMedia(.rateLimited, "x").isRetryable)
        #expect(!NexusError.siteMedia(.loginRequired, "x").isRetryable)
    }

    @Test("Unknown errors keep a short detail with links removed")
    func unknownDetail() {
        let failure = StderrClassifier.classify(
            stderr: "ERROR: [generic] abc: weird failure at https://rr3.googlevideo.com/videoplayback?sig=SECRET", exitCode: 1,
            site: .youtube)
        #expect(failure.kind == .unknown)
        #expect(failure.message.contains("weird failure at <link>"))
        #expect(!failure.message.contains("SECRET"))
    }

    @Test("X, Instagram and Facebook errors (yt-dlp 2026.11.23 wording) get plain classes, never the raw engine text")
    func socialSiteErrors() {
        let hint = ". Use --cookies-from-browser or --cookies for the authentication. See  https://github.com/yt-dlp/yt-dlp/wiki/FAQ#how-do-i-pass-cookies-to-yt-dlp  for how to manually pass cookies"
        let cases: [(String, SiteKind, SiteFailureKind)] = [
            ("ERROR: [twitter] 1650000000000000000: No video could be found in this tweet", .x, .noVideo),
            ("ERROR: [twitter] 1650000000000000000: Requested tweet is unavailable", .x, .unavailable),
            ("ERROR: [twitter] 1650000000000000000: Twitter API says: This Post was deleted by the Post author", .x, .unavailable),
            ("ERROR: [twitter] 1650000000000000000: Twitter API says: You\u{2019}re unable to view this Post because this account owner limits who can view their Posts", .x, .noAccess),
            ("ERROR: [twitter] 1650000000000000000: You are not authorized to view this protected tweet" + hint, .x, .loginRequired),
            ("ERROR: [twitter] 1650000000000000000: Video #2 is unavailable", .x, .unavailable),
            ("ERROR: [twitter] 1650000000000000000: Media #1 is not a video", .x, .noVideo),
            ("ERROR: [twitter:spaces] 1OdKrBnaEPXKX: Twitter Space not started yet", .x, .live),
            ("ERROR: [Instagram] C0abcdefgh: There is no video in this post", .instagram, .noVideo),
            ("ERROR: [Instagram] C0abcdefgh: This content is only available for registered users who follow this account" + hint, .instagram, .loginRequired),
            ("ERROR: [Instagram] C0abcdefgh: Restricted Video: You must be 18 years old or over to see this video" + hint, .instagram, .loginRequired),
            ("ERROR: [Instagram] C0abcdefgh: The webpage request was redirected to the login page. You have exceeded the rate-limit for accessing posts anonymously" + hint, .instagram, .loginRequired),
            ("ERROR: [facebook] 1234567890: The video is not available, Facebook said: \"This content isn't available right now\"", .facebook, .unavailable),
            ("ERROR: [facebook] 1234567890: No video found. Check if this post is accessible in your browser without being logged-in. If it is not, then use --cookies-from-browser or --cookies for the authentication.", .facebook, .loginRequired),
            ("ERROR: [facebook] 1234567890: No video found", .facebook, .noVideo),
        ]
        for (stderr, site, expected) in cases {
            let failure = StderrClassifier.classify(stderr: stderr, exitCode: 1, site: site)
            #expect(failure.kind == expected, "\(stderr.prefix(70))")
            #expect(!failure.message.contains("--"), "no command-line advice: \(failure.message)")
            #expect(!failure.message.contains("code 1"), "a plain message, not the engine's exit status")
        }
        #expect(StderrClassifier.classify(stderr: "ERROR: [twitter] 1: No video could be found in this tweet", exitCode: 1, site: .x).message
                == "This post has no video to download.")
    }

    @Test("Unknown errors drop yt-dlp's command-line advice")
    func unknownDetailWithoutAdvice() {
        let failure = StderrClassifier.classify(
            stderr: "ERROR: [generic] abc: Something new broke. Use --cookies-from-browser or --cookies for the authentication. See  https://example.com/faq", exitCode: 1,
            site: .facebook)
        #expect(failure.kind == .unknown)
        #expect(failure.message.hasSuffix("Something new broke."))
        #expect(!failure.message.contains("--"))
        #expect(StderrClassifier.withoutCommandLineAdvice("Unable to frob; please report this issue on GitHub") == "Unable to frob.")
        #expect(StderrClassifier.withoutCommandLineAdvice("Plain text stays") == "Plain text stays")
    }

    @Test("Picker notices for SABR / PO token and a missing JS runtime")
    func notices() {
        let stderr = """
        WARNING: [youtube] abc: Some web client https formats have been skipped as they are missing a url. YouTube is forcing SABR streaming for this client.
        WARNING: [youtube] No supported JavaScript runtime could be found.
        """
        #expect(StderrClassifier.notices(stderr: stderr, site: .youtube) == [
            "Some qualities may be missing (YouTube restriction).",
            "Install the JavaScript component for full YouTube quality.",
        ])
        #expect(StderrClassifier.notices(stderr: stderr, site: .x).isEmpty)
    }
}

@Suite("NetscapeCookieWriter")
struct NetscapeCookieWriterTests {
    @Test("File is 0600 in a 0700 folder, scoped to the site's domains, removable")
    func writesPrivateFile() throws {
        let work = try TempFolder()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let url = try NetscapeCookieWriter.write(cookieHeader: "SID=abc; HSID=def ; empty=; =skip", site: .youtube,
                                                 in: work.url, now: now)
        #expect(url == NetscapeCookieWriter.fileURL(in: work.url))
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines.first == "# Netscape HTTP Cookie File")
        let expiry = String(Int(now.timeIntervalSince1970) + 7200)
        #expect(lines.contains([".youtube.com", "TRUE", "/", "TRUE", expiry, "SID", "abc"].joined(separator: "\t")))
        #expect(lines.contains([".youtube.com", "TRUE", "/", "TRUE", expiry, "HSID", "def"].joined(separator: "\t")))
        #expect(lines.contains([".youtube.com", "TRUE", "/", "TRUE", expiry, "empty", ""].joined(separator: "\t")))
        #expect(lines.filter { !$0.hasPrefix("#") }.count == 3)
        // Writing again replaces a stale file (exclusive create after unlink).
        try NetscapeCookieWriter.write(cookieHeader: "SID=new", site: .youtube, in: work.url, now: now)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("SID\tnew"))
        NetscapeCookieWriter.remove(in: work.url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    @Test("X cookies cover x.com and twitter.com; other sites only their own domain")
    func domainMapping() throws {
        let x = try NetscapeCookieWriter.contents(cookieHeader: "auth_token=t; ct0=c", site: .x)
        #expect(x.contains(".x.com\tTRUE") && x.contains(".twitter.com\tTRUE"))
        for site in [SiteKind.dailymotion, .facebook, .instagram] {
            let text = try NetscapeCookieWriter.contents(cookieHeader: "a=b", site: site)
            let domains = Set(text.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { $0.split(separator: "\t").first.map(String.init) })
            #expect(domains == Set(site.cookieDomains))
        }
    }

    @Test("TAB, CR, LF and NUL in names or values are rejected")
    func injection() throws {
        let work = try TempFolder()
        for header in ["a=b\tevil", "a=b\nx.com\tTRUE", "a\r=b", "a=b\u{0}c"] {
            #expect(throws: NexusError.self) {
                try NetscapeCookieWriter.write(cookieHeader: header, site: .youtube, in: work.url)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: NetscapeCookieWriter.fileURL(in: work.url).path))
    }

    @Test("A symlink planted at the cookie path is not followed")
    func symlinkNotFollowed() throws {
        let work = try TempFolder()
        let target = work.url.appendingPathComponent("target.txt")
        try Data("original".utf8).write(to: target)
        let dir = work.url.appendingPathComponent("c")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("cookies.txt"), withDestinationURL: target)
        try NetscapeCookieWriter.write(cookieHeader: "a=b", site: .youtube, in: work.url)
        #expect(try String(contentsOf: target, encoding: .utf8) == "original")
    }
}

/// Temporary folder removed on deinit.
final class TempFolder: @unchecked Sendable {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("nxsm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}
