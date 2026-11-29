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
        /// A host name and port, or a user name and password, typed without "https://"
        /// ("localhost:8080/…", "nas:5000/…", "admin:secret@nas/…"), which reads as an unknown kind of
        /// link. (Dotted names such as "example.com:8080/…" get https:// added.)
        case missingScheme
        /// Two or more addresses on separate lines, which Batch Download adds together.
        case severalAddresses
        /// Invisible characters (zero-width spaces, line breaks…) copied along with the address.
        case hiddenCharacters
        /// Anything else: a word, a name with spaces, a missing "//", a label pasted with the address
        /// ("Link: https://…"), no or a malformed host name.
        case notAnAddress
    }

    /// Kinds of link that are never a host name typed without "https://", even with digits or an "@"
    /// after the colon ("tel:5551234", "sms:12345", "mailto:5551234@example.com", "sip:alice@example.com").
    static let nonWebSchemes: Set<String> = [
        "tel", "sms", "mailto", "geo", "facetime", "facetime-audio", "callto", "fax", "news", "sip", "sips", "xmpp", "javascript",
    ]

    /// The ``AddressProblem`` behind an error thrown by ``validateDownloadURL(_:)``.
    /// `input`: the text that was turned down, to tell "nas:5000/file" (a host and port) from a link type,
    /// and several addresses on separate lines from invisible characters.
    public static func addressProblem(for error: any Error, input: String = "") -> AddressProblem {
        switch error as? NexusError {
        case .invalidURL(Reason.empty)?: return .empty
        case .invalidURL(Reason.tooLong)?: return .tooLong
        case .invalidURL(Reason.invalidPort)?: return .badPort
        case .invalidURL(Reason.controlCharacters)?: return hasSeveralAddresses(input) ? .severalAddresses : .hiddenCharacters
        case .unsupportedScheme("magnet")?: return .magnetLink
        // "https:example.com" or "http:5000" (no "//"), "://example.com" and ":8080/x" name no other kind of link.
        case .unsupportedScheme(let scheme)? where scheme.isEmpty || downloadSchemes.contains(scheme):
            return .notAnAddress
        // "Link: https://…", "Size: 4 GB": a label, not a kind of link (none has a space right after its colon).
        case .unsupportedScheme(let scheme)? where remainder(of: input, after: scheme)?.first?.isWhitespace == true:
            return .notAnAddress
        // "localhost:8080/x", "nas:5000/x", "admin:secret@nas/x": a host name with a port, or a user name
        // and password, read as the kind of link.
        case .unsupportedScheme(let scheme)? where !nonWebSchemes.contains(scheme)
                && (scheme == "localhost" || startsWithPort(input, after: scheme) || startsWithUserInfo(input, after: scheme)):
            return .missingScheme
        case .unsupportedScheme(let scheme)?:
            return .otherLinkType(scheme)
        default: return .notAnAddress
        }
    }

    /// What follows "<scheme>:" at the start of `input`, or nil when `input` doesn't start with it.
    private static func remainder(of input: String, after scheme: String) -> Substring? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix(scheme + ":") else { return nil }
        return text.dropFirst(scheme.count + 1)
    }

    /// "nas:5000", "nas:5000/…", "nas:5000?…": 1 to 5 digits after the colon, then "/", "?", "#" or the end.
    private static func startsWithPort(_ input: String, after scheme: String) -> Bool {
        guard let rest = remainder(of: input, after: scheme) else { return false }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard (1...5).contains(digits.count) else { return false }
        guard let next = rest.dropFirst(digits.count).first else { return true }
        return next == "/" || next == "?" || next == "#"
    }

    /// "admin:secret@nas:5000/…": a password, "@" and a host name (and port) before the first "/", with no spaces.
    private static func startsWithUserInfo(_ input: String, after scheme: String) -> Bool {
        guard let rest = remainder(of: input, after: scheme) else { return false }
        let authority = rest.prefix { $0 != "/" }
        guard !authority.contains(where: \.isWhitespace), let at = authority.lastIndex(of: "@") else { return false }
        let host = authority[authority.index(after: at)...].prefix { $0 != "?" && $0 != "#" }
        return !host.isEmpty && host.allSatisfy { $0.isLetter || $0.isNumber || "-._:[]".contains($0) }
    }

    /// At least two lines of `input` are web addresses: several addresses pasted at once. Only the
    /// first 50 lines that aren't blank are read, so a long paste stays quick to check.
    private static func hasSeveralAddresses(_ input: String) -> Bool {
        var addresses = 0
        var read = 0
        for line in input.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            if (try? validateDownloadURL(text)) != nil {
                addresses += 1
                if addresses == 2 { return true }
            }
            read += 1
            if read == 50 { break }
        }
        return false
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
