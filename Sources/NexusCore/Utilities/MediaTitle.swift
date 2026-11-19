import Foundation

/// Turns a browser tab title into a file-name-friendly media title.
///
/// Browsers and sites decorate titles: `"(23) Big Buck Bunny - YouTube"`, `"Clip | Vimeo"`,
/// `"Talk — Internet Archive"`. Nexus names saved media after the content, so the unread-count
/// prefix and a trailing site name are removed. Nothing is invented: a title that is only the
/// site name, or empty, gives `nil` and the caller falls back to the media URL's own name.
public enum MediaTitle {
    static let separators = [" - ", " | ", " — ", " – ", " · ", " :: "]

    public static func clean(_ raw: String?, pageURL: URL?) -> String? {
        guard var title = raw?.components(separatedBy: .whitespacesAndNewlines).filter({ !$0.isEmpty })
            .joined(separator: " "), !title.isEmpty else { return nil }
        // Leading unread/notification counter: "(23) …", "(1) …"
        if let range = title.range(of: #"^\(\d{1,4}\+?\)\s*"#, options: .regularExpression) {
            title.removeSubrange(range)
        }
        let siteWords = Self.siteWords(pageURL)
        // Trailing " - Site" segments (repeat: "Clip - Channel | Site" keeps "Clip - Channel").
        for _ in 0..<2 {
            guard let (head, tail) = Self.lastSegment(of: title) else { break }
            let key = Self.key(tail)
            let isSite = !key.isEmpty && (siteWords.contains(where: { key.contains($0) || $0.contains(key) }))
            guard isSite, !head.isEmpty else { break }
            title = head
        }
        title = title.trimmingCharacters(in: .whitespaces)
        if title.isEmpty || siteWords.contains(Self.key(title)) { return nil }
        return Self.shorten(title)
    }

    /// Longest title kept for a file name, in characters (U10).
    public static let maxLength = 80

    /// Post-style titles (X: `NASA on X: "whole post text… https://t.co/…"`) become readable names:
    /// links are dropped, the quoted post is cut at its first sentence or word boundary.
    static func shorten(_ raw: String) -> String {
        var t = raw.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"“”/")))
        guard t.count > maxLength else { return t }
        let head = String(t.prefix(maxLength))
        if let end = head.lastIndex(where: { ".!?".contains($0) }), head.distance(from: head.startIndex, to: end) >= 30 {
            return String(head[...end]).trimmingCharacters(in: .whitespaces)
        }
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) >= 30 {
            return String(head[..<space]).trimmingCharacters(in: .whitespaces) + "…"
        }
        return head + "…"
    }

    static func lastSegment(of title: String) -> (String, String)? {
        var best: Range<String.Index>?
        for sep in separators {
            if let r = title.range(of: sep, options: .backwards), best == nil || r.lowerBound > best!.lowerBound { best = r }
        }
        guard let r = best else { return nil }
        return (String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces),
                String(title[r.upperBound...]).trimmingCharacters(in: .whitespaces))
    }

    /// Lower-cased letters and digits only ("Internet Archive" → "internetarchive").
    static func key(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Registrable-name words of the page host: "www.youtube.com" → ["youtube"], "archive.org" → ["archive"].
    static func siteWords(_ url: URL?) -> [String] {
        guard let host = url?.host?.lowercased() else { return [] }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return labels.map(Self.key).filter { $0.count >= 3 } }
        return [Self.key(labels[labels.count - 2])].filter { $0.count >= 3 }
    }
}
