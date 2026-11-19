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
        return title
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
