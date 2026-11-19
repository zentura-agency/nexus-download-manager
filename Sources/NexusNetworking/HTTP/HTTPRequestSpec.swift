import Foundation
import NexusCore

/// HTTP methods used by the download engine.
public enum HTTPMethod: String, Sendable, Hashable, CaseIterable {
    case get = "GET"
    case head = "HEAD"
}

/// User name and password for HTTP Basic/Digest or FTP login.
///
/// Credentials live only in memory and in the Keychain (see ``AuthenticationManager``).
/// `description` is redacted so the password never reaches logs.
public struct HTTPCredentials: Sendable, Hashable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    public var user: String
    public var password: String

    public init(user: String, password: String) {
        self.user = user
        self.password = password
    }

    public var description: String { "HTTPCredentials(user: <redacted>, password: <redacted>)" }
    public var debugDescription: String { description }
}

/// Everything needed to issue one HTTP request for a download.
///
/// Header precedence (lowest → highest): built-in defaults, ``headers`` (custom headers, minus
/// hop-by-hop/forbidden ones), then the explicit fields (``userAgent``, ``referrer``, ``range``,
/// ``ifRange``, ``cookies``, ``credentials``). See ``HTTPHeaderManager``.
public struct HTTPRequestSpec: Sendable, Hashable, CustomStringConvertible {
    public var url: URL
    public var method: HTTPMethod
    /// Custom headers (e.g. forwarded by the browser extension).
    public var headers: [HTTPHeader]
    /// Requested byte range (`Range: bytes=start-end`). A `206` response is then mandatory.
    public var range: ByteRange?
    /// `If-Range` validator: a strong ETag or a Last-Modified date
    /// (see ``HTTPResponseValidator/ifRangeValidator(etag:lastModified:)``).
    public var ifRange: String?
    /// Idle timeout for this request; nil uses the client's configured timeout.
    public var timeout: TimeInterval?
    /// Raw `Cookie` header value (sent only to the original host).
    public var cookies: String?
    /// Credentials sent as preemptive `Authorization: Basic` and used for auth challenges
    /// (only for the original host).
    public var credentials: HTTPCredentials?
    /// Overrides the client's default User-Agent.
    public var userAgent: String?
    public var referrer: URL?

    public init(
        url: URL,
        method: HTTPMethod = .get,
        headers: [HTTPHeader] = [],
        range: ByteRange? = nil,
        ifRange: String? = nil,
        timeout: TimeInterval? = nil,
        cookies: String? = nil,
        credentials: HTTPCredentials? = nil,
        userAgent: String? = nil,
        referrer: URL? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.range = range
        self.ifRange = ifRange
        self.timeout = timeout
        self.cookies = cookies
        self.credentials = credentials
        self.userAgent = userAgent
        self.referrer = referrer
    }

    /// Redacted description (no query string, cookies or credentials).
    public var description: String {
        var s = "\(method.rawValue) \(URLValidator.redacted(url))"
        if let r = range { s += " [\(r.httpRangeHeaderValue)]" }
        return s
    }
}
