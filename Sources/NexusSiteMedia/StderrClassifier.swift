import Foundation
import NexusCore

/// A classified engine failure with its plain user message.
public struct SiteFailure: Sendable, Hashable {
    public var kind: SiteFailureKind
    public var message: String

    public init(kind: SiteFailureKind, message: String) {
        self.kind = kind
        self.message = message
    }

    /// The error surfaced to the engine and the UI. DRM uses ``NexusError/protectedContent(_:)``
    /// so the picker shows its protected state.
    public var error: NexusError {
        kind == .drm ? .protectedContent("this video uses DRM") : .siteMedia(kind, message)
    }
}

/// Maps yt-dlp's stderr and exit status to a ``SiteFailure`` (case-insensitive substring match,
/// curly and straight apostrophes treated alike). `ERROR:` lines are preferred over the rest, so a
/// warning never decides the class.
public enum StderrClassifier {
    /// Ordered: the first matching class wins.
    static let signatures: [(SiteFailureKind, [String])] = [
        (.drm, ["drm protected", "drm-protected"]),
        (.live, ["this live event will begin", "live event will begin in", "premieres in", "space not started yet"]),
        (.geo, ["not available in your country", "available in your country", "geo restriction", "geo-restricted", "dm007"]),
        (.botCheck, ["sign in to confirm you're not a bot"]),
        // X, Instagram and Facebook wording from yt-dlp 2026.11.23's extractors (twitter.py,
        // instagram.py, facebook.py): protected or restricted posts, and Facebook's signed-out
        // "No video found. Check if this post is accessible in your browser without being logged-in".
        (.loginRequired, ["sign in to confirm your age", "age-restricted", "nsfw tweet requires authentication",
                          "login required", "rate-limit reached or login required",
                          "only available for registered users", "you need to log in",
                          "not authorized to view this protected tweet", "restricted video",
                          "redirected to the login page", "this content is unreachable",
                          "no video found. check if this post is accessible"]),
        (.noAccess, ["members-only", "available to this channel's members", "private video", "join this channel",
                     "limits who can view their posts"]),
        (.needsFFmpeg, ["ffmpeg is not installed", "ffprobe and ffmpeg not found", "ffmpeg not found"]),
        (.needsJSRuntime, ["without a js runtime", "no supported javascript runtime"]),
        // A text or photo post: "No video could be found in this tweet", "There is no video in this
        // post", "Media #2 is not a video", Facebook's (signed-in) "No video found".
        (.noVideo, ["no video could be found", "there is no video in this post", "is not a video", "no video found"]),
        (.noFormats, ["only images are available", "requested format is not available", "no video formats found"]),
        // Seen live: Dailymotion "x2iuewm: Not found.", YouTube "This video is unavailable".
        // X: "Requested tweet is unavailable", "Twitter API says: This Post was deleted…",
        // "Video #2 is unavailable"; Facebook: "The video is not available, Facebook said: …".
        (.unavailable, ["video unavailable", "this video is unavailable", "this video has been removed",
                        "has been removed", "no longer available", "video has been deleted", ": not found",
                        "http error 404", "this post is unavailable", "this page isn't available",
                        "sent an empty media response", "tweet is unavailable", "twitter api says",
                        "is unavailable", "the video is not available", "twitter space not found",
                        "replay is disabled"]),
        (.unsupported, ["unsupported url"]),
        (.forbidden, ["http error 403"]),
        (.rateLimited, ["http error 429", "too many requests"]),
        (.siteChanged, ["confirm you are on the latest version using", "unable to extract", "nsig extraction failed",
                        "signature extraction failed", "cannot parse data"]),
        (.network, ["timed out", "connection reset", "temporary failure in name resolution",
                    "nodename nor servname", "network is unreachable", "connection refused"]),
    ]

    /// Lowercased, apostrophes normalized.
    static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{02BC}", with: "'")
    }

    /// Classifies a finished run. Exit 2 is always an internal (argument) error.
    public static func classify(stderr: String, exitCode: Int32?, site: SiteKind?) -> SiteFailure {
        if exitCode == 2 {
            return SiteFailure(kind: .internalError, message: "Internal error: the site engine rejected Nexus's settings.")
        }
        let lines = stderr.split(whereSeparator: \.isNewline).map(String.init)
        let errorLines = lines.filter { $0.hasPrefix("ERROR:") }
        let text = normalize((errorLines.isEmpty ? lines : errorLines).joined(separator: "\n"))
        for (kind, needles) in signatures where needles.contains(where: { text.contains($0) }) {
            return SiteFailure(kind: kind, message: message(for: kind, site: site))
        }
        let detail = errorLines.first.map(Self.redactedDetail) ?? ""
        let base = exitCode.map { "The site engine stopped with an error (code \($0))." }
            ?? "The site engine stopped unexpectedly."
        return SiteFailure(kind: .unknown, message: detail.isEmpty ? base : base + " " + detail)
    }

    /// The plain message for a class.
    public static func message(for kind: SiteFailureKind, site: SiteKind?) -> String {
        // A page on any other site is "the site", not "Web".
        let named = site.flatMap { $0 == .web ? nil : $0 }
        let name = named?.displayName ?? "The site"
        switch kind {
        case .siteChanged: return "The site changed; updating the site engine…"
        case .botCheck:
            return "YouTube wants to confirm you're not a bot. Turn off VPN/proxy or use your YouTube browser session."
        case .loginRequired: return "\(name) requires you to be signed in to view this."
        case .noAccess: return "This video is private or members-only."
        case .drm: return "DRM-protected; can't be downloaded."
        case .geo: return "Not available in your region."
        case .unsupported: return "Nexus can't find a video at this address."
        case .forbidden: return "The site refused the download."
        case .rateLimited: return "The site is rate-limiting; retrying later."
        case .needsFFmpeg: return "This quality needs the ffmpeg component."
        case .needsJSRuntime: return "Install the JavaScript component for full YouTube support."
        case .noFormats:
            return site == .youtube || site == nil
                ? "YouTube returned no downloadable formats for this video right now."
                : "\(name) returned no downloadable formats right now."
        case .live: return "This is a live stream or premiere. Nexus can't download live streams yet."
        case .network: return "Couldn't reach \(named?.displayName ?? "the site"). Check your connection and try again."
        case .internalError: return "Internal error: the site engine rejected Nexus's settings."
        case .engineMissing: return "Site video support isn't installed. Install it in Settings."
        case .outputRejected: return "The site engine wrote a file outside its folder; it was not used."
        case .unknown: return "The site engine stopped with an error."
        case .unavailable: return "This video isn't available. It may have been removed or made private, or the link is wrong."
        case .noVideo: return "This post has no video to download."
        }
    }

    /// Picker info lines from warnings (SABR / PO token, missing JS runtime).
    public static func notices(stderr: String, site: SiteKind?) -> [String] {
        let text = normalize(stderr)
        var result: [String] = []
        if site == .youtube || site == nil {
            if ["forcing sabr streaming", "missing_pot", "po token", "some formats may be missing"].contains(where: text.contains) {
                result.append("Some qualities may be missing (YouTube restriction).")
            }
            if ["without a js runtime", "no supported javascript runtime"].contains(where: text.contains) {
                result.append("Install the JavaScript component for full YouTube quality.")
            }
        }
        return result
    }

    /// "ERROR: [site] id: text" → "text", URLs removed, at most 200 characters.
    static func redactedDetail(_ line: String) -> String {
        var text = String(line.dropFirst("ERROR:".count)).trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("["), let close = text.firstIndex(of: "]") {
            text = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if let colon = text.firstIndex(of: ":"), text.distance(from: text.startIndex, to: colon) <= 40,
               !text[..<colon].contains(" ") {
                text = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        text = withoutCommandLineAdvice(text)
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let w = word.lowercased()
            return w.hasPrefix("http://") || w.hasPrefix("https://") || w.contains("://") ? "<link>" : String(word)
        }
        text = words.joined(separator: " ")
        if text.count > 200 { text = String(text.prefix(200)) + "…" }
        return text
    }

    /// yt-dlp's advice for its own command line ("Use --cookies-from-browser or --cookies…",
    /// "Confirm you are on the latest version using yt-dlp -U", "please report this issue…") means
    /// nothing in Nexus: the text is cut where such advice starts.
    static func withoutCommandLineAdvice(_ text: String) -> String {
        let markers = ["use --", "using --", "pass --", "see --", "; please report", ". please report",
                       "please report this issue", "confirm you are on the latest version", "yt-dlp -u", "--"]
        let cut = markers.compactMap { text.range(of: $0, options: .caseInsensitive)?.lowerBound }.min()
        guard let cut else { return text }
        var kept = String(text[..<cut]).trimmingCharacters(in: .whitespaces)
        while let last = kept.last, ",;:(".contains(last) { kept.removeLast() }
        kept = kept.trimmingCharacters(in: .whitespaces)
        if !kept.isEmpty, let last = kept.last, !".!?".contains(last) { kept += "." }
        return kept
    }
}
