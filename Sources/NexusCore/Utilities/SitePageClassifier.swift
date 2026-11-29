import Foundation

/// A page URL recognized as a video on a supported site.
public struct SitePageMatch: Sendable, Hashable {
    public let site: SiteKind
    /// Canonical https URL for the video (tracking parameters, playlists and fragments removed).
    public let canonicalURL: URL
    /// The site's identifier of the video or post (video id, shortcode, status id…).
    public let mediaID: String

    public init(site: SiteKind, canonicalURL: URL, mediaID: String) {
        self.site = site
        self.canonicalURL = canonicalURL
        self.mediaID = mediaID
    }
}

/// Recognizes video pages of YouTube, Dailymotion, Facebook, Instagram, X and LinkedIn, and pages on other sites for the engine (pure, no network).
///
/// Strict on purpose, because accepted URLs are handed to the site engine:
/// - only `http`/`https`, no user name or password, default ports only, at most 4 KiB;
/// - the host must be one of an explicit list (`youtube.com.evil.tld`, `evil-youtube.com` and
///   punycode lookalikes never match);
/// - the path must be a known video pattern with a well-formed identifier.
///
/// The result's ``SitePageMatch/canonicalURL`` is rebuilt from the parsed identifier, so nothing of
/// the original string other than the identifier reaches the engine.
public enum SitePageClassifier {
    /// Longest URL accepted (bytes).
    public static let maxURLLength = 4096

    /// Exact hosts (lowercase, no trailing dot) and their site.
    static let hosts: [String: SiteKind] = [
        "youtube.com": .youtube, "www.youtube.com": .youtube, "m.youtube.com": .youtube,
        "music.youtube.com": .youtube, "youtu.be": .youtube,
        "youtube-nocookie.com": .youtube, "www.youtube-nocookie.com": .youtube,
        "dailymotion.com": .dailymotion, "www.dailymotion.com": .dailymotion, "dai.ly": .dailymotion,
        "geo.dailymotion.com": .dailymotion,
        "facebook.com": .facebook, "www.facebook.com": .facebook, "m.facebook.com": .facebook,
        "web.facebook.com": .facebook, "fb.watch": .facebook,
        "instagram.com": .instagram, "www.instagram.com": .instagram,
        "x.com": .x, "www.x.com": .x, "mobile.x.com": .x,
        "twitter.com": .x, "www.twitter.com": .x, "mobile.twitter.com": .x,
        "linkedin.com": .linkedin, "www.linkedin.com": .linkedin,
    ]

    /// The site a host belongs to (exact match against the allow-list), or nil.
    public static func site(forHost host: String) -> SiteKind? {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        return hosts[h]
    }

    /// Classifies a URL string (as typed or pasted). Leading/trailing whitespace is ignored.
    public static func classify(_ string: String) -> SitePageMatch? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxURLLength else { return nil }
        // No control characters, spaces or DEL anywhere.
        guard !trimmed.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else { return nil }
        guard let comps = URLComponents(string: trimmed) else { return nil }
        return classify(components: comps)
    }

    /// Classifies a URL.
    public static func classify(_ url: URL) -> SitePageMatch? {
        classify(url.absoluteString)
    }

    /// True when ``classify(_:)-swift.type.method`` would accept the URL.
    public static func isSitePage(_ url: URL) -> Bool { classify(url) != nil }

    // MARK: - Any other site

    /// A web page on any other site for the site engine (yt-dlp's extractors for about 1,800 sites,
    /// and its generic player detection). Only for an explicit user action ("Find Videos on This
    /// Page", the in-page button's site engine row). http(s) only, no user name or password, at
    /// most 4 KiB, a plain host name, and not on one of the named sites (their addresses are
    /// checked by ``classify(_:)-swift.type.method``, so a channel page there is never read as a
    /// page). The fragment is dropped.
    public static func webPage(_ url: URL) -> SitePageMatch? {
        let raw = url.absoluteString
        guard raw.utf8.count <= maxURLLength,
              !raw.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = comps.scheme?.lowercased(), scheme == "https" || scheme == "http",
              comps.user == nil, comps.password == nil,
              let rawHost = comps.percentEncodedHost, !rawHost.isEmpty,
              rawHost.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":" || $0 == "[" || $0 == "]") })
        else { return nil }
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard hosts[host] == nil, !host.hasPrefix("-") else { return nil }
        comps.fragment = nil
        comps.scheme = scheme
        guard let canonical = comps.url else { return nil }
        return SitePageMatch(site: .web, canonicalURL: canonical, mediaID: canonical.absoluteString)
    }

    /// The named-site match, else the any-site page match.
    public static func pageForSiteEngine(_ url: URL) -> SitePageMatch? {
        classify(url) ?? webPage(url)
    }

    // MARK: - Playlists

    /// A playlist, channel or album address on YouTube or Dailymotion:
    /// - `youtube.com/playlist?list=<id>` (also in a watch address: `watch?v=…&list=<id>`);
    /// - a channel: `/@handle`, `/@handle/videos|shorts|streams`, `/channel/<UC…>`, `/c/<name>`, `/user/<name>`;
    /// - `dailymotion.com/playlist/<id>`.
    public static func playlist(_ url: URL) -> SitePlaylistMatch? {
        guard url.absoluteString.utf8.count <= maxURLLength,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = comps.scheme?.lowercased(), scheme == "https" || scheme == "http",
              comps.user == nil, comps.password == nil,
              let rawHost = comps.percentEncodedHost else { return nil }
        if let port = comps.port, port != 443, port != 80 { return nil }
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard let site = hosts[host] else { return nil }
        let segments = comps.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let query = queryItems(comps)
        func isListID(_ s: String) -> Bool { isToken(s, lengths: 10...64) }
        switch site {
        case .youtube where host != "youtu.be" && !host.hasSuffix("youtube-nocookie.com"):
            if (segments == ["playlist"] || segments == ["watch"]), let list = query["list"], isListID(list),
               !list.hasPrefix("RD"), !list.hasPrefix("UL") {   // mixes and "uploads by" lists change every visit
                return SitePlaylistMatch(site: .youtube, canonicalURL: URL(string: "https://www.youtube.com/playlist?list=\(list)")!,
                                         playlistID: list)
            }
            guard let first = segments.first else { return nil }
            let tabs: Set<String> = ["videos", "shorts", "streams"]
            if first.hasPrefix("@"), isName(String(first.dropFirst()), lengths: 3...100), segments.count <= 2 {
                let tab = segments.count == 2 ? segments[1] : "videos"
                guard tabs.contains(tab) else { return nil }
                return SitePlaylistMatch(site: .youtube, canonicalURL: URL(string: "https://www.youtube.com/\(first)/\(tab)")!, playlistID: first)
            }
            if ["channel", "c", "user"].contains(first), segments.count >= 2, segments.count <= 3, isName(segments[1], lengths: 2...100) {
                let tab = segments.count == 3 ? segments[2] : "videos"
                guard tabs.contains(tab) else { return nil }
                return SitePlaylistMatch(site: .youtube, canonicalURL: URL(string: "https://www.youtube.com/\(first)/\(segments[1])/\(tab)")!,
                                         playlistID: segments[1])
            }
            return nil
        case .dailymotion where host != "dai.ly":
            guard segments.count == 2, segments[0] == "playlist", isDailymotionID(segments[1]) else { return nil }
            return SitePlaylistMatch(site: .dailymotion, canonicalURL: URL(string: "https://www.dailymotion.com/playlist/\(segments[1])")!,
                                     playlistID: segments[1])
        default:
            return nil
        }
    }

    /// The site, when `url` is an http(s) address on a supported site that is not a single video
    /// (a home page, channel, profile, playlist or search). Saving such a page would only save the
    /// site's HTML, so the New Download form explains it instead.
    public static func siteWithoutSingleVideo(_ url: URL) -> SiteKind? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, let site = site(forHost: host), classify(url) == nil else { return nil }
        return site
    }

    // MARK: - Parsing

    private static func classify(components comps: URLComponents) -> SitePageMatch? {
        guard let scheme = comps.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        guard comps.user == nil, comps.password == nil else { return nil }
        if let port = comps.port, port != 443, port != 80 { return nil }
        guard let rawHost = comps.percentEncodedHost, !rawHost.isEmpty,
              rawHost.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else {
            return nil
        }
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard let site = hosts[host] else { return nil }
        let segments = comps.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let query = queryItems(comps)
        switch site {
        case .youtube: return youtube(host: host, segments: segments, query: query)
        case .dailymotion: return dailymotion(host: host, segments: segments, query: query)
        case .facebook: return facebook(host: host, segments: segments, query: query)
        case .instagram: return instagram(segments: segments)
        case .x: return x(segments: segments)
        case .linkedin: return linkedin(segments: segments)
        case .web: return nil
        }
    }

    private static func queryItems(_ comps: URLComponents) -> [String: String] {
        var result: [String: String] = [:]
        for item in comps.queryItems ?? [] where result[item.name] == nil {
            result[item.name] = item.value ?? ""
        }
        return result
    }

    private static func make(_ site: SiteKind, _ string: String, id: String) -> SitePageMatch? {
        guard let url = URL(string: string) else { return nil }
        return SitePageMatch(site: site, canonicalURL: url, mediaID: id)
    }

    // MARK: YouTube

    static func isYouTubeID(_ s: String) -> Bool {
        s.utf8.count == 11 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    private static func youtube(host: String, segments: [String], query: [String: String]) -> SitePageMatch? {
        if host == "youtu.be" {
            guard segments.count == 1, isYouTubeID(segments[0]) else { return nil }
            return make(.youtube, "https://www.youtube.com/watch?v=\(segments[0])", id: segments[0])
        }
        let base = host == "music.youtube.com" ? "https://music.youtube.com" : "https://www.youtube.com"
        if host.hasSuffix("youtube-nocookie.com") {
            guard segments.count == 2, segments[0] == "embed", isYouTubeID(segments[1]) else { return nil }
            return make(.youtube, "https://www.youtube.com/watch?v=\(segments[1])", id: segments[1])
        }
        if segments == ["watch"] {
            guard let v = query["v"], isYouTubeID(v) else { return nil }
            return make(.youtube, "\(base)/watch?v=\(v)", id: v)
        }
        guard segments.count == 2, isYouTubeID(segments[1]) else { return nil }
        switch segments[0] {
        case "shorts": return make(.youtube, "https://www.youtube.com/shorts/\(segments[1])", id: segments[1])
        case "live", "embed", "v": return make(.youtube, "\(base)/watch?v=\(segments[1])", id: segments[1])
        default: return nil
        }
    }

    // MARK: Dailymotion

    static func isDailymotionID(_ s: String) -> Bool {
        (5...12).contains(s.utf8.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private static func dailymotion(host: String, segments: [String], query: [String: String]) -> SitePageMatch? {
        func canonical(_ raw: String) -> SitePageMatch? {
            // Old URLs append "_title-slug" to the id.
            let id = String(raw.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            guard isDailymotionID(id) else { return nil }
            return make(.dailymotion, "https://www.dailymotion.com/video/\(id)", id: id)
        }
        switch host {
        case "dai.ly":
            guard segments.count == 1 else { return nil }
            return canonical(segments[0])
        case "geo.dailymotion.com":
            guard let first = segments.first, first == "player.html" || first == "player",
                  let video = query["video"] else { return nil }
            return canonical(video)
        default:
            if segments.count == 2, segments[0] == "video" { return canonical(segments[1]) }
            if segments.count == 3, segments[0] == "embed", segments[1] == "video" { return canonical(segments[2]) }
            return nil
        }
    }

    // MARK: Facebook

    static func isNumericID(_ s: String) -> Bool {
        (5...25).contains(s.utf8.count) && s.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func isToken(_ s: String, lengths: ClosedRange<Int>) -> Bool {
        lengths.contains(s.utf8.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    /// Instagram user names and Facebook page names, which may contain dots ("nasa.gov", "john.smith").
    static func isName(_ s: String, lengths: ClosedRange<Int>) -> Bool {
        lengths.contains(s.utf8.count) && !s.allSatisfy({ $0 == "." })
            && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") }
    }

    private static func facebook(host: String, segments: [String], query: [String: String]) -> SitePageMatch? {
        func watch(_ id: String) -> SitePageMatch? {
            guard isNumericID(id) else { return nil }
            return make(.facebook, "https://www.facebook.com/watch/?v=\(id)", id: id)
        }
        if host == "fb.watch" {
            guard segments.count == 1, isToken(segments[0], lengths: 4...32) else { return nil }
            return make(.facebook, "https://fb.watch/\(segments[0])/", id: segments[0])
        }
        guard let first = segments.first else { return nil }
        switch first {
        case "watch":
            guard segments.count == 1, let v = query["v"] else { return nil }
            return watch(v)
        case "video.php":
            guard segments.count == 1, let v = query["v"] else { return nil }
            return watch(v)
        case "reel":
            guard segments.count == 2, isNumericID(segments[1]) else { return nil }
            return make(.facebook, "https://www.facebook.com/reel/\(segments[1])", id: segments[1])
        case "share":
            guard segments.count == 3, segments[1] == "v" || segments[1] == "r",
                  isToken(segments[2], lengths: 6...32) else { return nil }
            return make(.facebook, "https://www.facebook.com/share/\(segments[1])/\(segments[2])/", id: segments[2])
        case "videos":
            guard segments.count == 2 else { return nil }
            return watch(segments[1])
        default:
            // /<page>/videos/<id> and /<page>/videos/<slug>/<id>
            guard (3...4).contains(segments.count), segments[1] == "videos",
                  isName(first, lengths: 1...80), let last = segments.last else { return nil }
            return watch(last)
        }
    }

    // MARK: Instagram

    private static func instagram(segments: [String]) -> SitePageMatch? {
        func post(_ kind: String, _ code: String) -> SitePageMatch? {
            guard isToken(code, lengths: 5...64) else { return nil }
            let path = kind == "reels" ? "reel" : kind
            return make(.instagram, "https://www.instagram.com/\(path)/\(code)/", id: code)
        }
        let kinds: Set<String> = ["p", "reel", "reels", "tv"]
        if segments.count == 2, kinds.contains(segments[0]) { return post(segments[0], segments[1]) }
        if segments.count == 3, segments[0] == "stories" {
            guard isName(segments[1], lengths: 1...30), isNumericID(segments[2]) else { return nil }
            return make(.instagram, "https://www.instagram.com/stories/\(segments[1])/\(segments[2])/", id: segments[2])
        }
        // /<user>/p/<code> and /<user>/reel/<code>
        if segments.count == 3, kinds.contains(segments[1]), isName(segments[0], lengths: 1...30) {
            return post(segments[1], segments[2])
        }
        return nil
    }

    // MARK: LinkedIn

    /// A post: `/posts/<slug>-<id>-<4 characters>/` or `/feed/update/urn:li:activity:<id>/`
    /// (the addresses yt-dlp's LinkedIn extractor reads).
    private static func linkedin(segments: [String]) -> SitePageMatch? {
        if segments.count == 2, segments[0] == "posts" {
            let slug = segments[1]
            let parts = slug.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3, let suffix = parts.last, suffix.utf8.count == 4,
                  suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }),
                  isNumericID(parts[parts.count - 2]), parts[parts.count - 2].utf8.count >= 10,
                  slug.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_%.-".contains($0)) }) else { return nil }
            return make(.linkedin, "https://www.linkedin.com/posts/\(slug)/", id: parts[parts.count - 2])
        }
        if segments.count == 3, segments[0] == "feed", segments[1] == "update" {
            let urn = segments[2].removingPercentEncoding ?? segments[2]
            let prefix = "urn:li:activity:"
            guard urn.hasPrefix(prefix) else { return nil }
            let id = String(urn.dropFirst(prefix.count))
            guard isNumericID(id), id.utf8.count >= 10 else { return nil }
            return make(.linkedin, "https://www.linkedin.com/feed/update/urn:li:activity:\(id)/", id: id)
        }
        return nil
    }

    // MARK: X

    static func isXUser(_ s: String) -> Bool {
        (1...15).contains(s.utf8.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    private static func x(segments: [String]) -> SitePageMatch? {
        func status(_ user: String, _ id: String, rest: ArraySlice<String>) -> SitePageMatch? {
            guard isNumericID(id) else { return nil }
            // Optional "/video/<n>" or "/photo/<n>" after the id. "/video/<n>" is kept: yt-dlp then
            // downloads that video of a multi-video post instead of the first one.
            var suffix = ""
            if !rest.isEmpty {
                let r = Array(rest)
                guard r.count == 2, r[0] == "video" || r[0] == "photo", r[1].count <= 2,
                      r[1].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
                if r[0] == "video", let n = Int(r[1]), n >= 1 { suffix = "/video/\(n)" }
            }
            return make(.x, "https://x.com/\(user)/status/\(id)\(suffix)", id: id)
        }
        guard segments.count >= 3 else { return nil }
        if segments[0] == "i" {
            switch segments[1] {
            case "status": return status("i", segments[2], rest: segments.dropFirst(3))
            case "web":
                guard segments.count >= 4, segments[2] == "status" else { return nil }
                return status("i", segments[3], rest: segments.dropFirst(4))
            case "spaces":
                guard segments.count == 3, isToken(segments[2], lengths: 10...20),
                      segments[2].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
                return make(.x, "https://x.com/i/spaces/\(segments[2])", id: segments[2])
            default: return nil
            }
        }
        guard segments[1] == "status", isXUser(segments[0]) else { return nil }
        return status(segments[0], segments[2], rest: segments.dropFirst(3))
    }
}
