import Foundation
import NexusCore

/// Builds request headers for downloads.
///
/// Rules:
/// - `Accept-Encoding: identity` is always sent: transparent compression would make byte offsets
///   (ranges, resume, segment planning) meaningless.
/// - Custom headers are filtered: hop-by-hop headers, headers owned by the transport
///   (`Host`, `Content-Length`, …), headers that this manager controls (`Range`, `If-Range`,
///   `Accept-Encoding`) and conditional headers that could produce `304`/`412` are dropped, as are
///   names/values containing CR, LF or NUL (header injection).
/// - Explicit spec fields override custom headers (User-Agent, Referer, Cookie, Authorization).
public struct HTTPHeaderManager: Sendable, Hashable {
    /// User-Agent used when neither the spec nor custom headers provide one.
    public var defaultUserAgent: String

    public init(defaultUserAgent: String = DownloadSettings().userAgent) {
        self.defaultUserAgent = defaultUserAgent
    }

    /// Lowercased header names that are never taken from custom headers.
    public static let forbiddenHeaderNames: Set<String> = [
        // Hop-by-hop (RFC 9110 §7.6.1)
        "connection", "keep-alive", "proxy-connection", "transfer-encoding", "te", "trailer", "upgrade",
        // Owned by the transport / this manager
        "host", "content-length", "accept-encoding", "range", "if-range", "expect", "proxy-authorization",
        // Conditional requests would turn downloads into 304/412 responses
        "if-match", "if-none-match", "if-modified-since", "if-unmodified-since",
    ]

    /// Whether a custom header with this name is dropped.
    public static func isForbidden(_ name: String) -> Bool {
        forbiddenHeaderNames.contains(name.lowercased())
    }

    /// Whether a header name/value pair is syntactically safe (RFC 9110 token name, no CR/LF/NUL).
    public static func isSafe(name: String, value: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 256, value.utf8.count <= 16 * 1024 else { return false }
        let tokenChars = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~")
            .union(CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"))
        guard name.unicodeScalars.allSatisfy({ tokenChars.contains($0) }) else { return false }
        return !value.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" })
    }

    /// `Basic base64(user:password)`.
    public static func basicAuthorization(_ credentials: HTTPCredentials) -> String {
        "Basic " + Data("\(credentials.user):\(credentials.password)".utf8).base64EncodedString()
    }

    /// Final header fields for `spec`, keyed by canonical name.
    public func headerFields(for spec: HTTPRequestSpec) -> [String: String] {
        var fields: [String: String] = [:]
        var lowerToName: [String: String] = [:]
        func set(_ name: String, _ value: String) {
            let lower = name.lowercased()
            if let existing = lowerToName[lower] { fields.removeValue(forKey: existing) }
            lowerToName[lower] = name
            fields[name] = value
        }
        func value(_ name: String) -> String? {
            lowerToName[name.lowercased()].flatMap { fields[$0] }
        }

        for h in spec.headers where !Self.isForbidden(h.name) && Self.isSafe(name: h.name, value: h.value) {
            set(h.name, h.value)
        }
        set("User-Agent", nonEmpty(spec.userAgent) ?? value("User-Agent") ?? defaultUserAgent)
        if let ref = spec.referrer, let scheme = ref.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            set("Referer", ref.absoluteString)
        }
        if value("Accept") == nil { set("Accept", "*/*") }
        set("Accept-Encoding", "identity")
        if let range = spec.range {
            set("Range", range.httpRangeHeaderValue)
            if let ifRange = nonEmpty(spec.ifRange), Self.isSafe(name: "If-Range", value: ifRange) {
                set("If-Range", ifRange)
            }
        }
        if let cookies = nonEmpty(spec.cookies), Self.isSafe(name: "Cookie", value: cookies) {
            set("Cookie", cookies)
        }
        if let creds = spec.credentials {
            set("Authorization", Self.basicAuthorization(creds))
        }
        return fields
    }

    /// Builds the `URLRequest` for `spec` (caching disabled, cookies handled explicitly).
    public func makeRequest(for spec: HTTPRequestSpec, defaultTimeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: spec.url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: spec.timeout ?? defaultTimeout)
        request.httpMethod = spec.method.rawValue
        request.httpShouldHandleCookies = false
        for (name, value) in headerFields(for: spec) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    private func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return t
    }
}
