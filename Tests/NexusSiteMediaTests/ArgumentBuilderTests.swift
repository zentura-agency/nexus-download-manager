import Foundation
import NexusCore
import Testing
@testable import NexusSiteMedia

@Suite("YtDlpArgumentBuilder")
struct ArgumentBuilderTests {
    let runtime = URL(fileURLWithPath: "/private/tmp/nexus-runtime", isDirectory: true)
    let work = URL(fileURLWithPath: "/private/tmp/nexus-work/media-1", isDirectory: true)
    let page = URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc&list=PL123&utm_source=x")!

    func toolchain(js: SiteJSRuntime? = .deno(URL(fileURLWithPath: "/T/deno/current/deno")),
                   ffmpeg: URL? = nil) -> SiteToolchain {
        SiteToolchain(ytDlp: URL(fileURLWithPath: "/T/yt-dlp"), ytDlpVersion: "2026.10.26", jsRuntime: js,
                      ffmpegDirectory: ffmpeg, runtimeDirectory: runtime)
    }

    func selection(selector: String = "137+140/bv*[height<=1080][vcodec^=avc1]+ba[ext=m4a]/b[height<=1080][ext=mp4]",
                   merge: String? = "mp4", convert: String? = nil, title: String = "Video") -> MediaVariant {
        MediaVariant(id: "v-1080", kind: .sitePage, url: page, outputExtension: "mp4", label: title,
                     pageURL: page, formatSelector: selector, mux: .ffmpeg, audioConvert: convert, mergeFormat: merge)
    }

    static let fixedPrefix = ["--ignore-config", "--no-plugin-dirs", "--no-exec", "--no-batch-file", "--no-cookies-from-browser"]

    @Test("Resolve: hardened prefix first, -J, then -- and the canonical URL last")
    func resolveArgs() throws {
        let args = try YtDlpArgumentBuilder.resolveArguments(pageURL: page, toolchain: toolchain())
        #expect(Array(args.prefix(5)) == Self.fixedPrefix)
        #expect(args.suffix(3) == ["-J", "--", "https://www.youtube.com/watch?v=BaW_jenozKc"])
        #expect(args.contains("--cache-dir"))
        #expect(args[args.firstIndex(of: "--cache-dir")! + 1] == runtime.appendingPathComponent("cache/yt-dlp").path)
        for flag in ["--encoding", "--color", "--newline", "--no-playlist", "--socket-timeout", "--retries",
                     "--fragment-retries", "--abort-on-unavailable-fragments", "--no-mtime"] {
            #expect(args.contains(flag), "missing \(flag)")
        }
        #expect(args[args.firstIndex(of: "--js-runtimes")! + 1] == "deno:/T/deno/current/deno")
        #expect(!args.contains("--ffmpeg-location"))
        #expect(!args.contains("--cookies"))
    }

    @Test("Download: constant -o template, -P home/temp in the work folder, progress templates, NXF print")
    func downloadArgs() throws {
        let args = try YtDlpArgumentBuilder.downloadArguments(
            pageURL: page, selection: selection(), workDirectory: work,
            toolchain: toolchain(ffmpeg: URL(fileURLWithPath: "/T/ffmpeg/current")))
        #expect(Array(args.prefix(5)) == Self.fixedPrefix)
        #expect(args.last == "https://www.youtube.com/watch?v=BaW_jenozKc")
        #expect(args[args.count - 2] == "--")
        #expect(args[args.firstIndex(of: "-o")! + 1] == "nexus.%(format_id)s.%(ext)s")
        #expect(args.contains("home:" + work.path + "/out"))
        #expect(args.contains("temp:" + work.path + "/tmp"))
        #expect(args[args.firstIndex(of: "-f")! + 1].hasPrefix("137+140/"))
        #expect(args[args.firstIndex(of: "--merge-output-format")! + 1] == "mp4")
        #expect(args[args.firstIndex(of: "--ffmpeg-location")! + 1] == "/T/ffmpeg/current")
        #expect(args.filter { $0 == "--progress-template" }.count == 2)
        #expect(args.contains(YtDlpArgumentBuilder.progressTemplate))
        #expect(args.contains(YtDlpArgumentBuilder.postprocessTemplate))
        #expect(args[args.firstIndex(of: "--print")! + 1] == "after_move:NXF|%(filepath)j")
        #expect(args.contains("--no-simulate"))
        #expect(args.contains("--progress"))
        #expect(args[args.firstIndex(of: "-N")! + 1] == "4")
    }

    @Test("Node runtime disables the default runtimes first; no runtime passes --no-js-runtimes")
    func jsRuntimes() throws {
        let node = try YtDlpArgumentBuilder.resolveArguments(
            pageURL: page, toolchain: toolchain(js: .node(URL(fileURLWithPath: "/opt/homebrew/bin/node"))))
        let i = try #require(node.firstIndex(of: "--no-js-runtimes"))
        #expect(node[i + 1] == "--js-runtimes")
        #expect(node[i + 2] == "node:/opt/homebrew/bin/node")
        let none = try YtDlpArgumentBuilder.resolveArguments(pageURL: page, toolchain: toolchain(js: nil))
        #expect(none.contains("--no-js-runtimes"))
        #expect(!none.contains("--js-runtimes"))
    }

    @Test("Cookies are a file path only, with the browser's User-Agent; never a value")
    func cookiesArePaths() throws {
        let cookieFile = work.appendingPathComponent("c/cookies.txt")
        let args = try YtDlpArgumentBuilder.downloadArguments(
            pageURL: page, selection: selection(), workDirectory: work, toolchain: toolchain(),
            cookieFile: cookieFile, userAgent: "Mozilla/5.0 (Macintosh)")
        #expect(args[args.firstIndex(of: "--cookies")! + 1] == cookieFile.path)
        #expect(args[args.firstIndex(of: "--add-headers")! + 1] == "User-Agent:Mozilla/5.0 (Macintosh)")
        #expect(!args.contains { $0.contains("SID=") || $0.lowercased().hasPrefix("cookie:") })
        #expect(!args.contains("--add-header"))
        // A User-Agent alone (no cookies) is not passed.
        let noCookies = try YtDlpArgumentBuilder.resolveArguments(pageURL: page, toolchain: toolchain(), userAgent: "UA")
        #expect(!noCookies.contains("--add-headers"))
    }

    @Test("Non-http, credential-carrying or option-like URLs are rejected before anything runs")
    func urlValidation() {
        for bad in ["file:///etc/passwd", "https://user:pw@www.youtube.com/watch?v=BaW_jenozKc",
                    "https://www.youtube.com/watch?v=--exec=ls", "https://www.youtube.com/@NASA/community",
                    "javascript:alert(1)"] {
            let url = URL(string: bad)!
            #expect(throws: NexusError.self) {
                _ = try YtDlpArgumentBuilder.resolveArguments(pageURL: url, toolchain: toolchain())
            }
        }
    }

    @Test("A look-alike host is just another site: never treated as YouTube, never given a session")
    func lookalikesAreOtherSites() throws {
        // Any-site support (explicit user actions only) reads such a page as a plain web page.
        for raw in ["https://youtube.com.evil.tld/watch?v=BaW_jenozKc", "https://example.com/video.mp4"] {
            let match = try YtDlpArgumentBuilder.validatedPage(URL(string: raw)!)
            #expect(match.site == .web, "\(raw)")
            #expect(match.site.cookieDomains.isEmpty)
            let args = try YtDlpArgumentBuilder.resolveArguments(pageURL: URL(string: raw)!, toolchain: toolchain())
            #expect(args.last == raw && args[args.count - 2] == "--", "the address only after --")
            #expect(!args.contains("--cookies") && !args.contains("--add-headers"))
        }
    }

    @Test("Titles never reach argv; unsafe selectors, merge formats and user agents are refused")
    func noMetadataInArgv() throws {
        for title in ["%(title)s", "../../etc/passwd", "evil\n--exec rm", "--exec"] {
            let args = try YtDlpArgumentBuilder.downloadArguments(
                pageURL: page, selection: selection(title: title), workDirectory: work, toolchain: toolchain())
            #expect(!args.contains { $0.contains(title) })
        }
        for selector in ["--exec ls", "137 140", "137;rm", "", "137\n140", String(repeating: "1", count: 2000)] {
            #expect(throws: NexusError.self) {
                _ = try YtDlpArgumentBuilder.downloadArguments(pageURL: page, selection: selection(selector: selector),
                                                               workDirectory: work, toolchain: toolchain())
            }
        }
        #expect(throws: NexusError.self) {
            _ = try YtDlpArgumentBuilder.downloadArguments(pageURL: page, selection: selection(merge: "avi;"),
                                                           workDirectory: work, toolchain: toolchain())
        }
        for ua in ["--exec x", "UA\nX-Other: 1", String(repeating: "a", count: 600)] {
            #expect(throws: NexusError.self) {
                _ = try YtDlpArgumentBuilder.resolveArguments(pageURL: page, toolchain: toolchain(),
                                                              cookieFile: work.appendingPathComponent("c"), userAgent: ua)
            }
        }
        #expect(throws: NexusError.self) {
            _ = try YtDlpArgumentBuilder.resolveArguments(pageURL: page, toolchain: toolchain(),
                                                          options: SiteRunOptions(proxyURL: "file:///etc/passwd"))
        }
    }

    @Test("Denylist recognizes every dangerous option and spares the hardened negations")
    func denylist() {
        for flag in ["--exec", "--exec=ls", "--exec-before-download", "--netrc", "--netrc-location", "--netrc-cmd",
                     "--downloader", "--downloader-args", "--external-downloader", "--external-downloader-args",
                     "--enable-file-urls", "--allow-unplayable-formats", "--update", "--update-to", "-U",
                     "--config-locations", "--config-location", "--batch-file", "-a", "--plugin-dirs",
                     "--remote-components", "--print-to-file", "--write-link", "--write-url-link",
                     "--write-webloc-link", "--write-desktop-link", "--load-info-json", "--cookies-from-browser"] {
            #expect(YtDlpArgumentBuilder.isDenied(flag), "\(flag) should be denied")
        }
        for flag in Self.fixedPrefix + ["--cookies", "--no-js-runtimes", "--print", "-f", "--write-subs"] {
            #expect(!YtDlpArgumentBuilder.isDenied(flag), "\(flag) should be allowed")
        }
        #expect(throws: NexusError.self) { try YtDlpArgumentBuilder.assertSafe(["--exec", "x", "--", "u"]) }
        #expect(throws: NexusError.self) { try YtDlpArgumentBuilder.assertSafe(["-J", "u"]) }
        #expect(throws: NexusError.self) { try YtDlpArgumentBuilder.assertSafe(["-J", "--", "u", "extra"]) }
    }

    @Test("Every option combination: no denylisted flag, URL last after --, no cookie value, log summary is booleans only")
    func propertyOverAllCombinations() throws {
        let cookieValue = "SID=secret-session-value"
        let cookieFile = work.appendingPathComponent("c/cookies.txt")
        let selections: [MediaVariant] = [
            selection(),
            selection(selector: "137/bv[height<=1080][ext=mp4][vcodec^=avc1],140/ba[ext=m4a]", merge: nil),
            selection(selector: "ba/b", merge: nil, convert: nil),
            MediaVariant(id: "a-mp3", kind: .sitePage, url: page, outputExtension: "mp3", label: "MP3", pageURL: page,
                         formatSelector: "ba/b", audioOnly: true, audioConvert: "mp3", playlistIndex: 2),
        ]
        let runtimes: [SiteJSRuntime?] = [nil, .deno(URL(fileURLWithPath: "/T/deno")), .node(URL(fileURLWithPath: "/T/node"))]
        var count = 0
        for js in runtimes {
            for ffmpeg in [nil, URL(fileURLWithPath: "/T/ffmpeg")] {
                for useCookies in [false, true] {
                    for proxy in [nil, "socks5://127.0.0.1:9050"] {
                        for limit in [nil, Int64(500_000)] {
                            for sel in selections {
                                let options = SiteRunOptions(proxyURL: proxy, limitRateBytesPerSecond: limit)
                                let tc = toolchain(js: js, ffmpeg: ffmpeg)
                                let resolve = try YtDlpArgumentBuilder.resolveArguments(
                                    pageURL: page, toolchain: tc, cookieFile: useCookies ? cookieFile : nil,
                                    userAgent: "UA", options: options)
                                let download = try YtDlpArgumentBuilder.downloadArguments(
                                    pageURL: page, selection: sel, workDirectory: work, toolchain: tc,
                                    cookieFile: useCookies ? cookieFile : nil, userAgent: "UA", options: options)
                                for args in [resolve, download] {
                                    count += 1
                                    #expect(Array(args.prefix(5)) == Self.fixedPrefix)
                                    #expect(args[args.count - 2] == "--")
                                    #expect(args.last == "https://www.youtube.com/watch?v=BaW_jenozKc")
                                    #expect(!args.dropLast(2).contains { YtDlpArgumentBuilder.isDenied($0) })
                                    #expect(!args.contains { $0.contains(cookieValue) })
                                    #expect(args.filter { $0 == "--" }.count == 1)
                                }
                                let summary = YtDlpArgumentBuilder.logSummary(
                                    hasCookies: useCookies, hasProxy: proxy != nil, hasRateLimit: limit != nil,
                                    mode: "ffmpeg", engineVersion: "2026.10.26")
                                #expect(!summary.contains(cookieFile.path))
                                #expect(!summary.contains("youtube"))
                                #expect(!summary.contains("socks5"))
                            }
                        }
                    }
                }
            }
        }
        #expect(count == 3 * 2 * 2 * 2 * 2 * 4 * 2)
    }

    @Test("Required --help flags cover everything Nexus passes")
    func requiredFlags() {
        let flags = YtDlpArgumentBuilder.requiredHelpFlags
        for flag in ["--ignore-config", "--no-plugin-dirs", "--js-runtimes", "--no-js-runtimes", "--ffmpeg-location",
                     "--cookies", "--add-headers", "--proxy", "--limit-rate", "--merge-output-format", "--audio-format",
                     "--progress-template", "--print", "--no-simulate", "--playlist-items", "--progress-delta"] {
            #expect(flags.contains(flag), "missing \(flag)")
        }
        #expect(!flags.contains("--"))
        #expect(!flags.contains { YtDlpArgumentBuilder.isDenied($0) })
    }
}
