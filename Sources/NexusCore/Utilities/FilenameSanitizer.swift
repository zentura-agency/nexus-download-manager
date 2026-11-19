import Foundation

/// Produces safe, single-component file names from untrusted input
/// (URLs, Content-Disposition headers, browser metadata, torrent names).
public enum FilenameSanitizer {
    public static let maxUTF8Length = 255
    public static let fallbackName = "download"

    /// Returns a file name that contains no path separators, control characters,
    /// or leading dots, is non-empty, and fits in 255 UTF-8 bytes (extension preserved).
    /// For human titles (page/post titles), not paths: `/`, `\` and `:` are content, so they become
    /// separators-safe characters instead of cutting the title (B32). The result is then sanitized.
    public static func sanitizeTitle(_ raw: String, fallback: String = fallbackName) -> String {
        let flattened = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: " -")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return sanitize(flattened, fallback: fallback)
    }

    public static func sanitize(_ raw: String, fallback: String = fallbackName) -> String {
        var name = raw.precomposedStringWithCanonicalMapping
        // Drop anything up to the last path separator (both styles).
        if let idx = name.lastIndex(where: { $0 == "/" || $0 == "\\" }) {
            name = String(name[name.index(after: idx)...])
        }
        let forbidden = CharacterSet(charactersIn: ":/\\\u{0}")
            .union(.controlCharacters)
            .union(CharacterSet(charactersIn: "\u{202E}\u{202D}\u{200E}\u{200F}\u{2066}\u{2067}\u{2068}\u{2069}"))
        name = String(String.UnicodeScalarView(name.unicodeScalars.map { forbidden.contains($0) ? "_" : $0 }))
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // No hidden files / relative markers.
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Trailing dots/spaces are problematic on some filesystems.
        while let last = name.last, last == "." || last == " " { name.removeLast() }
        if name.isEmpty { name = fallback }
        return truncateUTF8(name, maxBytes: maxUTF8Length)
    }

    /// Truncates the base name so the whole name fits in `maxBytes` UTF-8 bytes, keeping the extension.
    public static func truncateUTF8(_ name: String, maxBytes: Int) -> String {
        guard name.utf8.count > maxBytes else { return name }
        let ext = (name as NSString).pathExtension
        let extPart = ext.isEmpty || ext.utf8.count > 16 ? "" : "." + ext
        var base = extPart.isEmpty ? name : String(name.dropLast(extPart.count))
        while base.utf8.count + extPart.utf8.count > maxBytes, !base.isEmpty {
            base.removeLast()
        }
        return base + extPart
    }

    /// Derives a file name from a URL's last path component (percent-decoded).
    public static func fileName(from url: URL) -> String? {
        let last = url.lastPathComponent
        guard !last.isEmpty, last != "/" else { return nil }
        let decoded = last.removingPercentEncoding ?? last
        let sanitized = sanitize(decoded, fallback: "")
        return sanitized.isEmpty ? nil : sanitized
    }

    /// Returns `name` or `name (n).ext` for the first `n` where `exists` returns false.
    public static func uniqueName(_ name: String, exists: (String) -> Bool) -> String {
        guard exists(name) else { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let base = ext.isEmpty ? name : ns.deletingPathExtension
        for n in 1..<10_000 {
            let candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            if !exists(candidate) { return truncateUTF8(candidate, maxBytes: maxUTF8Length) }
        }
        return "\(base)-\(UUID().uuidString.prefix(8))" + (ext.isEmpty ? "" : ".\(ext)")
    }

    /// Appends an extension inferred from a MIME type when the name has none.
    public static func ensureExtension(_ name: String, mimeType: String?) -> String {
        guard (name as NSString).pathExtension.isEmpty, let mime = mimeType?.lowercased() else { return name }
        let map: [String: String] = [
            "application/zip": "zip", "application/pdf": "pdf", "application/x-apple-diskimage": "dmg",
            "application/gzip": "gz", "application/x-tar": "tar", "application/x-7z-compressed": "7z",
            "application/vnd.rar": "rar", "application/x-rar-compressed": "rar",
            "application/x-bittorrent": "torrent", "application/json": "json", "text/plain": "txt",
            "text/html": "html", "text/csv": "csv", "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif",
            "image/webp": "webp", "video/mp4": "mp4", "video/webm": "webm", "video/quicktime": "mov",
            "video/x-matroska": "mkv", "audio/mpeg": "mp3", "audio/mp4": "m4a", "audio/ogg": "ogg",
            "audio/flac": "flac", "audio/wav": "wav", "application/octet-stream": "",
        ]
        let base = mime.split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? mime
        guard let ext = map[base], !ext.isEmpty else { return name }
        return truncateUTF8("\(name).\(ext)", maxBytes: maxUTF8Length)
    }
}

/// RFC 6266 / RFC 5987 Content-Disposition filename extraction.
public enum ContentDispositionParser {
    /// Returns the (unsanitized) file name, preferring `filename*` over `filename`.
    public static func fileName(from header: String) -> String? {
        var plain: String?
        var extended: String?
        for part in splitParameters(header) {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let key = part[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var value = part[part.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if key == "filename*" {
                // charset'lang'percent-encoded
                let pieces = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                if pieces.count == 3 {
                    let charset = pieces[0].lowercased()
                    let encoded = String(pieces[2])
                    if charset == "utf-8" || charset.isEmpty {
                        extended = encoded.removingPercentEncoding
                    } else if charset == "iso-8859-1" {
                        extended = decodeLatin1Percent(encoded)
                    }
                }
            } else if key == "filename" {
                if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                    value = String(value.dropFirst().dropLast())
                    value = value.replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                }
                plain = value
            }
        }
        let result = extended ?? plain
        guard let r = result, !r.isEmpty else { return nil }
        return r
    }

    private static func splitParameters(_ header: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        var escaped = false
        for ch in header {
            if escaped { current.append(ch); escaped = false; continue }
            if ch == "\\" && inQuotes { current.append(ch); escaped = true; continue }
            if ch == "\"" { inQuotes.toggle(); current.append(ch); continue }
            if ch == ";" && !inQuotes { parts.append(current); current = ""; continue }
            current.append(ch)
        }
        parts.append(current)
        return parts
    }

    private static func decodeLatin1Percent(_ s: String) -> String? {
        var bytes: [UInt8] = []
        var it = s.utf8.makeIterator()
        while let b = it.next() {
            if b == UInt8(ascii: "%") {
                guard let h = it.next(), let l = it.next(),
                      let v = UInt8(String(bytes: [h, l], encoding: .ascii) ?? "", radix: 16) else { return nil }
                bytes.append(v)
            } else {
                bytes.append(b)
            }
        }
        return String(bytes: bytes, encoding: .isoLatin1)
    }
}
