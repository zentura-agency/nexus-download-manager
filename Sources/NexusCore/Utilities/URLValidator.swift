import Foundation

/// Validation of user/browser-supplied URLs and redirects.
public enum URLValidator {
    public static let downloadSchemes: Set<String> = ["http", "https", "ftp"]

    /// Parses and validates a download URL string. Adds `https://` when the input has no scheme
    /// but looks like a host name. Rejects non-network schemes (file, javascript, data, …).
    public static func validateDownloadURL(_ input: String) throws -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NexusError.invalidURL(Reason.empty) }
        guard trimmed.count <= 32 * 1024 else { throw NexusError.invalidURL(Reason.tooLong) }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw NexusError.invalidURL(Reason.controlCharacters)
        }
        var candidate = trimmed
        var addedScheme = false
        if !candidate.contains("://") {
            if candidate.lowercased().hasPrefix("magnet:") { throw NexusError.unsupportedScheme("magnet") }
            if let colon = candidate.firstIndex(of: ":"), !candidate[..<colon].contains(".") ,
               candidate[..<colon].allSatisfy({ $0.isLetter }) {
                throw NexusError.unsupportedScheme(String(candidate[..<colon]).lowercased())
            }
            candidate = "https://" + candidate
            addedScheme = true
        }
        guard let url = URL(string: candidate) ?? URL(string: candidate.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlQueryAllowed).union(CharacterSet(charactersIn: "#%"))) ?? "") else {
            throw NexusError.invalidURL(trimmed)
        }
        try validate(url)
        // Without a scheme, only text that looks like a host name counts as an address: a single
        // word such as "asdf" is not a URL. ("http://nas/file", with a scheme, stays valid.)
        if addedScheme, let host = url.host, !looksLikeHostName(host) {
            throw NexusError.invalidURL("“\(trimmed)” isn't a web address")
        }
        return url
    }

    /// A dotted name (example.com, 192.168.1.10), an IPv6 literal, or localhost.
    static func looksLikeHostName(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return h == "localhost" || h.contains(":") || h.contains(".")
    }

    /// Validates an already-parsed URL.
    public static func validate(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased() else { throw NexusError.invalidURL(url.absoluteString) }
        guard downloadSchemes.contains(scheme) else { throw NexusError.unsupportedScheme(scheme) }
        guard let host = url.host, !host.isEmpty else { throw NexusError.invalidURL("missing host") }
        guard host.count <= 253 else { throw NexusError.invalidURL("host too long") }
        guard isValidHost(host) else { throw NexusError.invalidURL("invalid host") }
        if let port = url.port, !(1...65535).contains(port) { throw NexusError.invalidURL(Reason.invalidPort) }
    }

    // MARK: - Problems in plain words

    /// Why ``validateDownloadURL(_:)`` turned down what someone typed or pasted, so a form can say it
    /// in plain words. The thrown ``NexusError`` stays as it is: logs and the engine's own errors use it.
    public enum AddressProblem: Sendable, Hashable {
        /// Nothing but spaces.
        case empty
        /// Longer than any address Nexus accepts.
        case tooLong
        /// A `magnet:` link, which is for torrents.
        case magnetLink
        /// Another kind of link (`file:`, `mailto:`, `javascript:`…), named by its scheme in lower case.
        case otherLinkType(String)
        /// A port number outside 1–65535.
        case badPort
        /// A host name and port typed without "https://" ("localhost:8080/…", "nas:5000/…"), which
        /// reads as an unknown kind of link. (Dotted names such as "example.com:8080/…" get https:// added.)
        case missingScheme
        /// Invisible characters (zero-width spaces, line breaks…) copied along with the address.
        case hiddenCharacters
        /// Anything else: a word, a name with spaces, a missing "//", no or a malformed host name.
        case notAnAddress
    }

    /// The ``AddressProblem`` behind an error thrown by ``validateDownloadURL(_:)``.
    /// `input`: the text that was turned down, to tell "nas:5000/file" (a host and port) from a link type.
    public static func addressProblem(for error: any Error, input: String = "") -> AddressProblem {
        switch error as? NexusError {
        case .invalidURL(Reason.empty)?: return .empty
        case .invalidURL(Reason.tooLong)?: return .tooLong
        case .invalidURL(Reason.invalidPort)?: return .badPort
        case .invalidURL(Reason.controlCharacters)?: return .hiddenCharacters
        case .unsupportedScheme("magnet")?: return .magnetLink
        // "localhost:8080/x" or "nas:5000/x": a host name and port, read as the kind of link.
        case .unsupportedScheme(let scheme)? where scheme == "localhost" || startsWithPort(input, after: scheme):
            return .missingScheme
        // "https:example.com" (no "//") and "://example.com" name no other kind of link.
        case .unsupportedScheme(let scheme)? where !scheme.isEmpty && !downloadSchemes.contains(scheme):
            return .otherLinkType(scheme)
        default: return .notAnAddress
        }
    }

    private static func startsWithPort(_ input: String, after scheme: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix(scheme + ":") else { return false }
        return text.dropFirst(scheme.count + 1).first?.isASCII == true && text.dropFirst(scheme.count + 1).first?.isNumber == true
    }

    /// Reasons of ``NexusError/invalidURL(_:)`` that ``addressProblem(for:)`` tells apart.
    private enum Reason {
        static let empty = "empty"
        static let tooLong = "URL too long"
        static let invalidPort = "invalid port"
        static let controlCharacters = "control characters in URL"
    }

    /// Host names may contain letters (including IDN), digits, '-', '.', '_' ; IPv6 literals
    /// (as returned by URL.host, without brackets) may contain hex digits and ':'.
    static func isValidHost(_ host: String) -> Bool {
        if host.contains(":") {
            return host.unicodeScalars.allSatisfy { $0 == ":" || $0 == "." || CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        guard host.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return !host.hasPrefix(".") && !host.contains("..")
    }

    /// Validates a redirect hop. Blocks scheme changes to non-HTTP(S) and HTTPS→HTTP downgrades
    /// unless explicitly allowed.
    public static func validateRedirect(from: URL, to: URL, allowInsecure: Bool) throws {
        guard let toScheme = to.scheme?.lowercased(), toScheme == "http" || toScheme == "https" else {
            throw NexusError.unsupportedScheme(to.scheme ?? "")
        }
        guard to.host?.isEmpty == false else { throw NexusError.invalidURL(to.absoluteString) }
        if from.scheme?.lowercased() == "https", toScheme == "http", !allowInsecure {
            throw NexusError.insecureRedirect(from: from.absoluteString, to: to.absoluteString)
        }
    }

    /// Returns true if `host` equals or is a subdomain of any domain in `domains`.
    public static func host(_ host: String, matchesAnyOf domains: [String]) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        for d in domains {
            let domain = d.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". *"))
            guard !domain.isEmpty else { continue }
            if h == domain || h.hasSuffix("." + domain) { return true }
        }
        return false
    }

    /// Removes user-info and returns (sanitizedURL, username, password).
    public static func extractCredentials(_ url: URL) -> (URL, String?, String?) {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.user != nil || comps.password != nil else { return (url, nil, nil) }
        let user = comps.user
        let password = comps.password
        comps.user = nil
        comps.password = nil
        return (comps.url ?? url, user, password)
    }

    /// Redacts query string and credentials for logs.
    public static func redacted(_ url: URL) -> String {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "<url>" }
        c.user = nil
        c.password = nil
        // The query and fragment (tokens, signatures) are replaced by a literal "…" appended after
        // the fact: put through URLComponents it was percent-encoded and showed as "?%E2%80%A6".
        let hadQuery = c.query != nil
        let hadFragment = c.fragment != nil
        c.query = nil
        c.fragment = nil
        guard let base = c.string else { return "<url>" }
        return base + (hadQuery ? "?…" : "") + (hadFragment ? "#…" : "")
    }

    /// Splits multi-line batch input into validated URLs, expanding simple numeric
    /// ranges such as `file[01-10].zip`. Invalid lines are returned separately.
    public static func parseBatch(_ text: String, maxExpansion: Int = 10_000) -> (urls: [URL], invalid: [String]) {
        var urls: [URL] = []
        var invalid: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let s = line.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty, !s.hasPrefix("#") else { continue }
            for expanded in expandRange(s, limit: maxExpansion) {
                if let u = try? validateDownloadURL(expanded) { urls.append(u) } else { invalid.append(expanded) }
            }
        }
        return (urls, invalid)
    }

    /// Expands the first `[a-b]` numeric range in a string, preserving zero padding.
    public static func expandRange(_ s: String, limit: Int) -> [String] {
        guard let open = s.firstIndex(of: "["), let close = s[open...].firstIndex(of: "]") else { return [s] }
        let inner = s[s.index(after: open)..<close]
        let parts = inner.split(separator: "-")
        guard parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]), a <= b, b - a < limit else { return [s] }
        let width = parts[0].count
        let prefix = s[..<open]
        let suffix = s[s.index(after: close)...]
        return (a...b).map { n in
            var num = String(n)
            if parts[0].hasPrefix("0") || width == parts[1].count, num.count < width {
                num = String(repeating: "0", count: width - num.count) + num
            }
            return "\(prefix)\(num)\(suffix)"
        }
    }
}
