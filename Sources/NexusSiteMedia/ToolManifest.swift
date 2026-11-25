import Foundation
import NexusCore

/// Where site tools may be downloaded from.
public struct ToolSourcePolicy: Sendable, Hashable {
    /// GitHub REST API root (`https://api.github.com`).
    public var apiBaseURL: URL
    /// ffmpeg builds (`https://ffmpeg.martin-riedl.de`).
    public var ffmpegBaseURL: URL
    /// Exact hosts any request or redirect may reach.
    public var allowedHosts: Set<String>
    /// Production requires https everywhere; tests use a local http server.
    public var requireHTTPS: Bool

    public init(apiBaseURL: URL, ffmpegBaseURL: URL, allowedHosts: Set<String>, requireHTTPS: Bool = true) {
        self.apiBaseURL = apiBaseURL
        self.ffmpegBaseURL = ffmpegBaseURL
        self.allowedHosts = allowedHosts
        self.requireHTTPS = requireHTTPS
    }

    public static let production = ToolSourcePolicy(
        apiBaseURL: URL(string: "https://api.github.com")!,
        ffmpegBaseURL: URL(string: "https://ffmpeg.martin-riedl.de")!,
        allowedHosts: ["api.github.com", "github.com", "objects.githubusercontent.com",
                       "release-assets.githubusercontent.com", "ffmpeg.martin-riedl.de"])

    /// Throws unless `url` uses an allowed scheme and host and carries no credentials.
    public func check(_ url: URL) throws {
        let scheme = url.scheme?.lowercased() ?? ""
        let okScheme = scheme == "https" || (!requireHTTPS && scheme == "http")
        guard okScheme, let host = url.host?.lowercased(), allowedHosts.contains(host),
              url.user == nil, url.password == nil else {
            throw NexusError.siteMedia(.engineMissing, "A site tool download was refused (unexpected source).")
        }
    }
}

/// Network access for tool installs. Never goes through the download engine (whose output is
/// quarantined) and never sends cookies.
public protocol ToolFetching: Sendable {
    func data(from url: URL, maxBytes: Int) async throws -> Data
    /// Downloads to `destination` (replaced).
    func download(from url: URL, to destination: URL, maxBytes: Int64) async throws
    /// Where `url` ends up after redirects (each hop checked against the policy). Used to pin a
    /// "latest" link to one concrete build before fetching its file and checksum.
    func finalURL(for url: URL) async throws -> URL
    /// Like `data(from:)`, but sends `If-None-Match: etag`. Returns nil data when the server says
    /// "not modified" (304). GitHub doesn't count 304 answers against its hourly request limit.
    func conditionalData(from url: URL, etag: String?, maxBytes: Int) async throws -> (data: Data?, etag: String?)
}

extension ToolFetching {
    public func finalURL(for url: URL) async throws -> URL { url }
    public func conditionalData(from url: URL, etag: String?, maxBytes: Int) async throws -> (data: Data?, etag: String?) {
        (try await data(from: url, maxBytes: maxBytes), nil)
    }
}

/// `URLSession` fetcher: ephemeral, no cookies or cache, every redirect checked against the policy.
public final class URLSessionToolFetcher: NSObject, ToolFetching, URLSessionTaskDelegate, @unchecked Sendable {
    private let policy: ToolSourcePolicy
    private let session: URLSession

    public init(policy: ToolSourcePolicy) {
        self.policy = policy
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 30 * 60
        config.httpAdditionalHeaders = ["User-Agent": "NexusDownloadManager-ToolInstaller"]
        session = URLSession(configuration: config)
        super.init()
    }

    deinit { session.invalidateAndCancel() }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, (try? policy.check(url)) != nil else { return nil }
        return request
    }

    private func request(_ url: URL) throws -> URLRequest {
        try policy.check(url)
        var request = URLRequest(url: url)
        if url.host?.lowercased() == policy.apiBaseURL.host?.lowercased() {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        return request
    }

    private static func checkStatus(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw NexusError.network("no HTTP response", retryable: true) }
        guard (200..<300).contains(http.statusCode) else {
            if let message = rateLimitMessage(status: http.statusCode,
                                              remaining: http.value(forHTTPHeaderField: "X-RateLimit-Remaining"),
                                              reset: http.value(forHTTPHeaderField: "X-RateLimit-Reset"),
                                              retryAfter: http.value(forHTTPHeaderField: "Retry-After")) {
                throw NexusError.siteMedia(.rateLimited, message)
            }
            throw NexusError.httpStatus(http.statusCode)
        }
    }

    /// GitHub allows 60 unauthenticated API requests per hour per network address. When that is used
    /// up (by any app on the network) it answers 403/429; say so plainly, with the time to try again,
    /// instead of a bare "HTTP 403". Nil for other failures.
    static func rateLimitMessage(status: Int, remaining: String?, reset: String?, retryAfter: String?,
                                 now: Date = Date()) -> String? {
        guard status == 403 || status == 429 else { return nil }
        var when: Date?
        if let reset, let epoch = TimeInterval(reset) { when = Date(timeIntervalSince1970: epoch) }
        if when == nil, let retryAfter, let seconds = TimeInterval(retryAfter) { when = now.addingTimeInterval(seconds) }
        guard remaining == "0" || (status == 429 && when != nil) || (retryAfter != nil && when != nil) else { return nil }
        let base = "GitHub, where the site tools come from, is limiting requests from this network right now."
        guard let when, when > now else { return base + " Try again in a few minutes." }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return base + " Try again after \(formatter.string(from: when))."
    }

    public func data(from url: URL, maxBytes: Int) async throws -> Data {
        let (data, response) = try await session.data(for: try request(url), delegate: self)
        try Self.checkStatus(response)
        guard data.count <= maxBytes else { throw NexusError.siteMedia(.engineMissing, "A site tool download was too large.") }
        return data
    }

    public func conditionalData(from url: URL, etag: String?, maxBytes: Int) async throws -> (data: Data?, etag: String?) {
        var request = try request(url)
        if let etag, !etag.isEmpty { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await session.data(for: request, delegate: self)
        let http = response as? HTTPURLResponse
        if http?.statusCode == 304 { return (nil, etag) }
        try Self.checkStatus(response)
        guard data.count <= maxBytes else { throw NexusError.siteMedia(.engineMissing, "A site tool download was too large.") }
        return (data, http?.value(forHTTPHeaderField: "ETag"))
    }

    public func finalURL(for url: URL) async throws -> URL {
        // A one-byte GET, not HEAD: ffmpeg.martin-riedl.de's "latest" redirect answers HEAD with 404
        // for many User-Agents (seen live), but always redirects GET requests.
        var probe = try request(url)
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, response) = try await session.data(for: probe, delegate: self)
        try Self.checkStatus(response)
        guard let final = response.url else { throw NexusError.network("no final address", retryable: true) }
        try policy.check(final)
        return final
    }

    public func download(from url: URL, to destination: URL, maxBytes: Int64) async throws {
        let (temp, response) = try await session.download(for: try request(url), delegate: self)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Self.checkStatus(response)
        let size = (try? FileManager.default.attributesOfItem(atPath: temp.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size <= maxBytes else { throw NexusError.siteMedia(.engineMissing, "A site tool download was too large.") }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
    }
}

/// The GitHub release fields Nexus uses.
struct GitHubRelease: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        var name: String
        var browserDownloadURL: String
        var digest: String?
        var size: Int64?
        enum CodingKeys: String, CodingKey {
            case name, browserDownloadURL = "browser_download_url", digest, size
        }
    }

    var tagName: String
    var immutable: Bool?
    var draft: Bool?
    var assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name", immutable, draft, assets
    }

    func asset(named name: String) -> Asset? { assets.first { $0.name == name } }
}

/// One installed version of a tool.
struct InstalledToolVersion: Codable, Sendable, Hashable {
    var version: String
    var channel: SiteEngineChannel?
    /// SHA-256 of the downloaded archive.
    var archiveSHA256: String
    /// Executables (path relative to the version folder) and their SHA-256, re-checked once per session.
    var executables: [String: String]
    /// The main executable (relative path).
    var mainExecutable: String
    var installedAt: Date
    var sourceURL: String
    /// yt-dlp lists curl_cffi impersonation targets (Dailymotion, Instagram and Facebook need it).
    var hasImpersonation: Bool?
}

/// Current and previous (rollback) version of a tool.
struct ToolRecord: Codable, Sendable, Hashable {
    var current: InstalledToolVersion?
    var previous: InstalledToolVersion?
    /// ffmpeg: signing Team ID seen at the first install (trust on first use).
    var teamID: String?
    /// Plain reason when the tool was set aside by the integrity check.
    var problem: String?
}

/// `Tools/state.json`.
struct ToolsState: Codable, Sendable, Hashable {
    var formatVersion = 1
    var tools: [String: ToolRecord] = [:]

    subscript(tool: SiteTool) -> ToolRecord {
        get { tools[tool.rawValue] ?? ToolRecord() }
        set { tools[tool.rawValue] = newValue }
    }
}
