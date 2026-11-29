import Foundation

/// Finds the file links of a web page (pure, no network): folder listings (Apache, nginx, h5ai's
/// no-JavaScript list, IIS), download pages, mirrors.
///
/// - Reads `<a href>` (quoted or bare) and `<base href>`; decodes HTML entities; resolves relative
///   links against the page.
/// - Keeps http(s) links to files: the last path part has an extension that isn't a web page
///   (`html`, `php`…); folders (`…/`), the parent folder, sort links (`?C=N;O=D`), fragments,
///   `javascript:`/`mailto:` and data links are dropped.
/// - Same host as the page by default (a listing's files are on its own server).
/// - In page order, each link once.
public enum PageLinkExtractor {
    /// Largest page read (bytes); listings of a few thousand files fit easily.
    public static let maxPageBytes = 8 << 20
    /// Most links returned.
    public static let maxLinks = 5_000

    static let pageExtensions: Set<String> = [
        "html", "htm", "xhtml", "shtml", "php", "php3", "php5", "asp", "aspx", "jsp", "jspx", "cgi", "pl", "cfm", "do", "action",
    ]

    /// Stream playlists (HLS, DASH, HDS, Smooth Streaming): a short text file that lists a video's
    /// pieces. Download saves only that text; the site engine fetches the video itself.
    public static let streamPlaylistExtensions: Set<String> = ["m3u8", "mpd", "f4m", "ism", "isml"]

    /// Types of file people download: installers, video, audio, documents and archives (the built-in
    /// categories); programs, disk images and macro documents (the safety check's lists); images,
    /// subtitles and torrents. Two endings are left out because many more page addresses end in them
    /// than files do: ".com" ("…/wiki/Amazon.com") and ".js" ("…/wiki/Node.js").
    static let knownFileExtensions: Set<String> = {
        var types = Set(CategoryClassifier.builtIn.flatMap(\.fileExtensions))
        types.formUnion(DownloadSafety.programExtensions)
        types.formUnion(DownloadSafety.archiveExtensions)
        types.formUnion(DownloadSafety.macroExtensions)
        types.formUnion(["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff", "svg", "ico", "psd",
                         "dng", "raw", "srt", "vtt", "torrent"])
        types.subtract(["com", "js"])
        return types.subtracting(streamPlaylistExtensions)
    }()

    /// File links of `html`, which was served from `pageURL` (after redirects).
    public static func fileLinks(inHTML html: String, pageURL: URL, sameHostOnly: Bool = true) -> [URL] {
        let base = baseURL(in: html, pageURL: pageURL)
        var seen = Set<String>()
        var result: [URL] = []
        for raw in hrefs(in: html) {
            guard result.count < maxLinks else { break }
            let href = decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty, !href.hasPrefix("#") else { continue }
            let lower = href.lowercased()
            if lower.hasPrefix("javascript:") || lower.hasPrefix("mailto:") || lower.hasPrefix("data:") || lower.hasPrefix("tel:") { continue }
            guard let resolved = URL(string: href, relativeTo: base)?.absoluteURL
                    ?? URL(string: href.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "", relativeTo: base)?.absoluteURL,
                  var comps = URLComponents(url: resolved, resolvingAgainstBaseURL: false),
                  let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = comps.host, !host.isEmpty else { continue }
            if sameHostOnly, host.lowercased() != (pageURL.host ?? "").lowercased() { continue }
            comps.fragment = nil
            guard let url = comps.url, isFileLink(url) else { continue }
            if seen.insert(url.absoluteString).inserted { result.append(url) }
        }
        return result
    }

    /// True when `url` names a file: a last path part with an extension that isn't a web page.
    public static func isFileLink(_ url: URL) -> Bool {
        let path = url.path
        guard !path.isEmpty, !url.absoluteString.hasSuffix("/") else { return false }
        let name = url.lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, ext.count <= 12, !pageExtensions.contains(ext) else { return false }
        return ext.allSatisfy { $0.isLetter || $0.isNumber }
    }

    /// True when `url` links to a known type of file people download (Setup.dmg, tool.zip, Talk.mp4,
    /// photo.jpg; see ``knownFileExtensions``). Stricter than ``isFileLink(_:)``: a page whose name
    /// has a dot ("article.v2", "story.ghtml", archive.org's "gd1977-05-08.sbd.hicks.4982.sbeok.shnf")
    /// and a stream playlist (.m3u8, .mpd) are not files here.
    public static func isKnownFileLink(_ url: URL) -> Bool {
        isFileLink(url) && knownFileExtensions.contains(fileExtension(of: url))
    }

    /// The file name a link shows (decoded last path part).
    public static func fileName(of url: URL) -> String {
        url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
    }

    /// Lower-cased extension of a link ("mp4"), or "" when none.
    public static func fileExtension(of url: URL) -> String {
        (fileName(of: url) as NSString).pathExtension.lowercased()
    }

    /// A folder name for a page's files: its last path part ("Season 01"), else its host.
    public static func folderName(for pageURL: URL) -> String {
        let last = pageURL.path.split(separator: "/").last.map(String.init)
        let decoded = last.flatMap { $0.removingPercentEncoding ?? $0 }
        let name = decoded.flatMap { (($0 as NSString).pathExtension.isEmpty) ? $0 : ($0 as NSString).deletingPathExtension }
        return FilenameSanitizer.sanitizeTitle(name?.isEmpty == false ? name! : (pageURL.host ?? "Links"), fallback: "Links")
    }

    // MARK: Parsing

    private static let hrefPattern = try! NSRegularExpression(
        pattern: #"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))"#, options: [.caseInsensitive])
    private static let basePattern = try! NSRegularExpression(
        pattern: #"<base\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))"#, options: [.caseInsensitive])

    static func hrefs(in html: String) -> [String] {
        let ns = html as NSString
        return hrefPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            for group in 1...3 where m.range(at: group).location != NSNotFound {
                return ns.substring(with: m.range(at: group))
            }
            return nil
        }
    }

    static func baseURL(in html: String, pageURL: URL) -> URL {
        let ns = html as NSString
        guard let m = basePattern.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return pageURL }
        for group in 1...3 where m.range(at: group).location != NSNotFound {
            let href = decodeEntities(ns.substring(with: m.range(at: group)))
            if let url = URL(string: href, relativeTo: pageURL)?.absoluteURL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                return url
            }
        }
        return pageURL
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (entity, value) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            out = out.replacingOccurrences(of: entity, with: value, options: .caseInsensitive)
        }
        // Numeric entities: &#47; &#x2F;
        let pattern = try! NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);")
        let ns = out as NSString
        var result = ""
        var last = 0
        for m in pattern.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let body = ns.substring(with: m.range(at: 1))
            let code = body.hasPrefix("x") || body.hasPrefix("X") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            if let code, let scalar = Unicode.Scalar(code) { result.unicodeScalars.append(scalar) } else { result += ns.substring(with: m.range) }
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}

/// Reads a web page and lists its file links (folder listings, download pages).
public protocol PageLinkGrabbing: Sendable {
    /// - Returns: the page's final address (after redirects) and its file links.
    func fileLinks(onPage url: URL) async throws -> (pageURL: URL, links: [URL])
}
