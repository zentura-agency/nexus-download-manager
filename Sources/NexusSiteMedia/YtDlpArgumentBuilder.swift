import Foundation
import NexusCore

/// Per-run settings that change the engine's argv (from Nexus settings).
public struct SiteRunOptions: Sendable, Hashable {
    /// `--proxy` URL (http, https or socks), nil for none.
    public var proxyURL: String?
    /// Set when the user's proxy can't be passed safely (it needs a password, which would show in
    /// the process list): site runs are refused instead of bypassing the proxy.
    public var proxyRefusal: String?
    /// `--limit-rate` in bytes per second, nil for unlimited.
    public var limitRateBytesPerSecond: Int64?
    /// Prefer H.264/AAC MP4 rows in the picker.
    public var preferCompatibleMP4: Bool
    /// `-N` concurrent fragments for HLS/DASH.
    public var concurrentFragments: Int

    public init(proxyURL: String? = nil, limitRateBytesPerSecond: Int64? = nil, preferCompatibleMP4: Bool = true,
                concurrentFragments: Int = 4, proxyRefusal: String? = nil) {
        self.proxyURL = proxyURL
        self.proxyRefusal = proxyRefusal
        self.limitRateBytesPerSecond = limitRateBytesPerSecond
        self.preferCompatibleMP4 = preferCompatibleMP4
        self.concurrentFragments = concurrentFragments
    }
}

/// Builds every yt-dlp command line Nexus runs. Nothing else may assemble yt-dlp arguments.
///
/// Invariants (unit-tested):
/// - every run starts with the hardened prefix (`--ignore-config --no-plugin-dirs --no-exec …`);
/// - the page URL passes ``SitePageClassifier`` and is replaced by its canonical form, and it is
///   always the last argument, right after `--`;
/// - the output template is the constant ``outputTemplate`` (no titles or metadata);
/// - no denylisted option (``isDenied(_:)``) ever appears;
/// - cookies are only ever a file path (`--cookies`), never a value.
public enum YtDlpArgumentBuilder {
    /// `-o`: constant, so resumed runs find their `.part` files and no metadata reaches a path.
    public static let outputTemplate = "nexus.%(format_id)s.%(ext)s"
    public static let progressTemplate = "download:NXP|%(info.format_id|)s|%(progress.status|)s|%(progress.downloaded_bytes|)s|%(progress.total_bytes|)s|%(progress.total_bytes_estimate|)s|%(progress.speed|)s|%(progress.eta|)s|%(progress.fragment_index|)s|%(progress.fragment_count|)s"
    public static let postprocessTemplate = "postprocess:NXPP|%(progress.status|)s|%(progress.postprocessor|)s"
    public static let finalPathTemplate = "after_move:NXF|%(filepath)j"

    static let allowedMergeFormats: Set<String> = ["mp4", "mkv", "webm"]
    static let allowedAudioConversions: Set<String> = ["mp3", "opus", "m4a"]

    // MARK: Validation

    /// Accepts a named site's video page, or (for an explicit user action) a page on any other
    /// site; returns the canonical form.
    public static func validatedPage(_ url: URL) throws -> SitePageMatch {
        guard let match = SitePageClassifier.pageForSiteEngine(url) else {
            throw NexusError.siteMedia(.unsupported, "Nexus can't find a video at this address.")
        }
        let canonical = match.canonicalURL.absoluteString
        guard !canonical.hasPrefix("-"), canonical.utf8.count <= SitePageClassifier.maxURLLength else {
            throw NexusError.siteMedia(.unsupported, "Nexus can't find a video at this address.")
        }
        return match
    }

    static func checkValue(_ value: String, maxLength: Int, what: String) throws {
        guard !value.isEmpty, value.utf8.count <= maxLength, !value.hasPrefix("-"),
              !value.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw NexusError.invalidArgument("unsafe \(what)")
        }
    }

    static func checkSelector(_ selector: String) throws {
        // "@": format IDs from HLS playlist names, e.g. Dailymotion's 60 fps "hls-1080@60" (yt-dlp
        // reads it as part of the name). The selector is one argv element; no shell is involved.
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-+,/[]<>=!^$*.:~?()@")
        guard !selector.isEmpty, selector.count <= 1024, !selector.hasPrefix("-"),
              selector.allSatisfy({ allowed.contains($0) }) else {
            throw NexusError.invalidArgument("unsafe format selector")
        }
    }

    /// `-S` fields: letters, digits and `:,+~.-` only (e.g. `res:1080,vcodec:h264,acodec:aac,ext:mp4:m4a`).
    static func checkFormatSort(_ sort: String) throws {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:,+~.-")
        guard !sort.isEmpty, sort.count <= 200, !sort.hasPrefix("-"), sort.allSatisfy({ allowed.contains($0) }) else {
            throw NexusError.invalidArgument("unsafe format sort")
        }
    }

    static func checkProxy(_ proxy: String) throws {
        try checkValue(proxy, maxLength: 2048, what: "proxy")
        guard let comps = URLComponents(string: proxy), let scheme = comps.scheme?.lowercased(),
              ["http", "https", "socks4", "socks4a", "socks5", "socks5h"].contains(scheme), comps.host?.isEmpty == false,
              !proxy.contains(where: \.isWhitespace) else {
            throw NexusError.invalidArgument("unsupported proxy URL")
        }
    }

    // MARK: Prefix

    /// The fixed, hardened options that start every run.
    public static func hardenedPrefix(toolchain: SiteToolchain, cookieFile: URL?, userAgent: String?,
                                      options: SiteRunOptions) throws -> [String] {
        var args = [
            "--ignore-config", "--no-plugin-dirs", "--no-exec", "--no-batch-file", "--no-cookies-from-browser",
            "--cache-dir", toolchain.ytDlpCacheDirectory.path,
            "--encoding", "utf-8", "--color", "never", "--newline",
        ]
        switch toolchain.jsRuntime {
        case .deno(let url)?: args += ["--js-runtimes", "deno:" + url.path]
        case .node(let url)?: args += ["--no-js-runtimes", "--js-runtimes", "node:" + url.path]
        case nil: args += ["--no-js-runtimes"]
        }
        if let ffmpeg = toolchain.ffmpegDirectory { args += ["--ffmpeg-location", ffmpeg.path] }
        args += [
            "--no-playlist", "--socket-timeout", "30", "--retries", "10", "--fragment-retries", "10",
            "--abort-on-unavailable-fragments", "--no-mtime",
        ]
        if let cookieFile {
            guard cookieFile.path.hasPrefix("/") else { throw NexusError.invalidArgument("cookie file path") }
            args += ["--cookies", cookieFile.path]
            if let userAgent {
                try checkValue(userAgent, maxLength: 512, what: "user agent")
                // `--user-agent` is a deprecated alias in current yt-dlp (not in --help); use the header form.
                args += ["--add-headers", "User-Agent:" + userAgent]
            }
        }
        if let refusal = options.proxyRefusal {
            throw NexusError.siteMedia(.network, refusal)
        }
        if let proxy = options.proxyURL {
            if proxy.isEmpty {
                args += ["--proxy", ""] // Nexus is set to "no proxy": connect directly, ignore the system proxy
            } else {
                try checkProxy(proxy)
                args += ["--proxy", proxy]
            }
        }
        if let limit = options.limitRateBytesPerSecond, limit > 0 {
            args += ["--limit-rate", String(limit)]
        }
        return args
    }

    // MARK: Commands

    /// `-J` (single JSON document) for the quality picker. `flat`: a page on any other site may
    /// hold several videos; they are listed, not each read in full.
    public static func resolveArguments(pageURL: URL, toolchain: SiteToolchain, cookieFile: URL? = nil,
                                        userAgent: String? = nil, options: SiteRunOptions = SiteRunOptions(),
                                        flat: Bool = false) throws -> [String] {
        let page = try validatedPage(pageURL)
        let args = try hardenedPrefix(toolchain: toolchain, cookieFile: cookieFile, userAgent: userAgent, options: options)
            + ["-J"] + (flat ? ["--flat-playlist"] : []) + ["--", page.canonicalURL.absoluteString]
        try assertSafe(args)
        return args
    }

    /// Most videos listed from one playlist.
    public static let maxPlaylistItems = 1000

    /// The playlist, channel or album page `url`, flat: titles and pages of its videos, not their formats.
    public static func playlistArguments(pageURL: URL, toolchain: SiteToolchain,
                                         options: SiteRunOptions = SiteRunOptions()) throws -> [String] {
        let canonical = try SitePageClassifier.playlist(pageURL)?.canonicalURL ?? validatedPage(pageURL).canonicalURL
        guard !canonical.absoluteString.hasPrefix("-") else { throw NexusError.siteMedia(.unsupported, "Nexus can't find a video at this address.") }
        let args = try hardenedPrefix(toolchain: toolchain, cookieFile: nil, userAgent: nil, options: options)
            + ["-J", "--flat-playlist", "--yes-playlist", "--playlist-items", "1:\(maxPlaylistItems)", "--", canonical.absoluteString]
        try assertSafe(args)
        return args
    }

    /// Delegated download of the selection stored in `selection` into `<workDirectory>/out`
    /// (partial files in `<workDirectory>/tmp`).
    public static func downloadArguments(pageURL: URL, selection: MediaVariant, workDirectory: URL,
                                         toolchain: SiteToolchain, cookieFile: URL? = nil, userAgent: String? = nil,
                                         options: SiteRunOptions = SiteRunOptions()) throws -> [String] {
        let page = try validatedPage(pageURL)
        guard let selector = selection.formatSelector else {
            throw NexusError.invalidArgument("the site selection has no format")
        }
        try checkSelector(selector)
        var args = try hardenedPrefix(toolchain: toolchain, cookieFile: cookieFile, userAgent: userAgent, options: options)
        args += ["-f", selector]
        if let merge = selection.mergeFormat {
            guard allowedMergeFormats.contains(merge) else { throw NexusError.invalidArgument("merge format") }
            args += ["--merge-output-format", merge]
        }
        if let convert = selection.audioConvert {
            guard allowedAudioConversions.contains(convert) else { throw NexusError.invalidArgument("audio format") }
            args += ["-x", "--audio-format", convert, "--audio-quality", "0"]
        }
        if let sort = selection.formatSort {
            try checkFormatSort(sort)
            args += ["-S", sort]
        }
        if let remux = selection.remuxVideo {
            // Playlist items: whatever the site serves, the file has the container chosen up front.
            guard allowedMergeFormats.contains(remux) else { throw NexusError.invalidArgument("remux format") }
            args += ["--remux-video", remux]
        }
        if let index = selection.playlistIndex {
            guard (1...1000).contains(index) else { throw NexusError.invalidArgument("playlist item") }
            args += ["--playlist-items", String(index)]
        }
        let fragments = min(16, max(1, options.concurrentFragments))
        let out = workDirectory.appendingPathComponent("out", isDirectory: true).path
        let tmp = workDirectory.appendingPathComponent("tmp", isDirectory: true).path
        args += [
            "-N", String(fragments),
            "-P", "home:" + out, "-P", "temp:" + tmp, "-o", outputTemplate,
            "--progress", "--progress-delta", "0.5",
            "--progress-template", progressTemplate,
            "--progress-template", postprocessTemplate,
            "--print", finalPathTemplate, "--no-simulate",
            "--", page.canonicalURL.absoluteString,
        ]
        try assertSafe(args)
        return args
    }

    /// `--version`, `--help` and `--list-impersonate-targets` for the install-time check.
    public static func capabilityArguments(_ query: String) -> [String] {
        ["--ignore-config", "--no-plugin-dirs", "--color", "never", "--encoding", "utf-8", query]
    }

    // MARK: Denylist

    static let deniedExact: Set<String> = [
        "-U", "-a", "--batch-file", "--enable-file-urls", "--allow-unplayable-formats", "--plugin-dirs",
        "--remote-components", "--print-to-file", "--load-info-json", "--cookies-from-browser",
    ]
    static let deniedPrefixes = [
        "--exec", "--netrc", "--downloader", "--external-downloader", "--update", "--config-location",
    ]

    /// True for options Nexus must never pass (code execution, other downloaders, self-update,
    /// config/plugin loading, DRM, browser cookie stores, file URLs, link files).
    public static func isDenied(_ argument: String) -> Bool {
        guard argument.hasPrefix("-") else { return false }
        let name = String(argument.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        if deniedExact.contains(name) { return true }
        if deniedPrefixes.contains(where: { name.hasPrefix($0) }) { return true }
        if name.hasPrefix("--write-"), name.hasSuffix("link") { return true }
        return false
    }

    /// Throws when argv breaks an invariant: a denylisted option, no `--`, or anything after the URL.
    public static func assertSafe(_ argv: [String]) throws {
        guard let separator = argv.lastIndex(of: "--"), separator == argv.count - 2 else {
            throw NexusError.siteMedia(.internalError, "Internal error: unsafe site engine arguments.")
        }
        for argument in argv[..<separator] where isDenied(argument) {
            throw NexusError.siteMedia(.internalError, "Internal error: unsafe site engine arguments.")
        }
        // The only header Nexus passes on the command line is the browser's User-Agent; cookies and
        // other secrets never go in argv (visible to `ps`).
        for (i, argument) in argv[..<separator].enumerated() where argument == "--add-headers" {
            let value = i + 1 < separator ? argv[i + 1] : ""
            guard value.lowercased().hasPrefix("user-agent:") else {
                throw NexusError.siteMedia(.internalError, "Internal error: unsafe site engine arguments.")
            }
        }
    }

    /// Long options Nexus passes; the install check requires each one in `--help`.
    public static var requiredHelpFlags: [String] {
        let runtime = URL(fileURLWithPath: "/nexus-check")
        var flags = Set<String>()
        let toolchains = [
            SiteToolchain(ytDlp: runtime, ytDlpVersion: "", jsRuntime: .deno(runtime), ffmpegDirectory: runtime,
                          runtimeDirectory: runtime),
            SiteToolchain(ytDlp: runtime, ytDlpVersion: "", jsRuntime: .node(runtime), runtimeDirectory: runtime),
        ]
        let selection = MediaVariant(id: "check", kind: .sitePage, url: URL(string: "https://www.youtube.com/watch?v=aaaaaaaaaaa")!,
                                     outputExtension: "mp4", label: "", formatSelector: "18", audioConvert: "mp3",
                                     mergeFormat: "mp4", playlistIndex: 1)
        let options = SiteRunOptions(proxyURL: "http://127.0.0.1:1", limitRateBytesPerSecond: 1)
        for toolchain in toolchains {
            let args = (try? downloadArguments(pageURL: selection.url, selection: selection, workDirectory: runtime,
                                               toolchain: toolchain, cookieFile: runtime, userAgent: "UA", options: options)) ?? []
            for arg in args where arg.hasPrefix("--") && arg != "--" { flags.insert(arg) }
        }
        return flags.sorted()
    }

    /// Log-safe description of a run: booleans only, never argv, URLs or cookie paths.
    public static func logSummary(hasCookies: Bool, hasProxy: Bool, hasRateLimit: Bool, mode: String,
                                  engineVersion: String) -> String {
        "mode=\(mode) engine=\(engineVersion) cookies=\(hasCookies) proxy=\(hasProxy) rateLimit=\(hasRateLimit)"
    }
}

extension SiteRunOptions {
    /// Maps Nexus's proxy settings to yt-dlp: nil = use the system proxy, "" = direct.
    /// A proxy that needs a password is refused rather than bypassed or put on the command line.
    public static func proxy(from settings: ProxySettings) -> (url: String?, refusal: String?) {
        switch settings.kind {
        case .system: return (nil, nil)
        case .none: return ("", nil)
        case .http, .https, .socks5:
            let host = settings.host.trimmingCharacters(in: .whitespaces)
            guard !host.isEmpty, (1...65_535).contains(settings.port) else {
                return (nil, "Site videos can't start: the proxy in Settings > Network has no host or port.")
            }
            if settings.hasPassword {
                return (nil, "Site videos can't use a proxy that needs a password yet. Use a proxy without a password, or the system proxy.")
            }
            let scheme = settings.kind == .socks5 ? "socks5" : settings.kind.rawValue
            var comps = URLComponents()
            comps.scheme = scheme
            comps.host = host
            comps.port = settings.port
            let user = settings.username.trimmingCharacters(in: .whitespaces)
            if !user.isEmpty { comps.user = user }
            return (comps.string, nil)
        }
    }
}
