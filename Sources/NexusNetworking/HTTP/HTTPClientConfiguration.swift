import Foundation
import NexusCore

/// Immutable configuration of an ``HTTPClient`` (a URLSession configuration cannot change after
/// creation; build a new client when settings change).
public struct HTTPClientConfiguration: Sendable, Hashable {
    /// Idle timeout per request (`timeoutIntervalForRequest`).
    public var requestTimeout: TimeInterval
    /// Upper bound for a whole transfer (`timeoutIntervalForResource`).
    public var resourceTimeout: TimeInterval
    /// `httpMaximumConnectionsPerHost` (never below 32 so segmented downloads are not throttled).
    public var maxConnectionsPerHost: Int
    /// Default User-Agent.
    public var userAgent: String
    public var allowInsecureRedirects: Bool
    public var maxRedirects: Int
    public var proxy: ProxyConfiguration
    /// Default buffer limits for ``HTTPClient/stream(_:bufferLimits:)``.
    public var bufferLimits: StreamBufferLimits

    public static let minimumConnectionsPerHost = 32

    public init(
        requestTimeout: TimeInterval = 30,
        resourceTimeout: TimeInterval = 7 * 24 * 3600,
        maxConnectionsPerHost: Int = 32,
        userAgent: String = DownloadSettings().userAgent,
        allowInsecureRedirects: Bool = false,
        maxRedirects: Int = 10,
        proxy: ProxyConfiguration = .system,
        bufferLimits: StreamBufferLimits = .default
    ) {
        self.requestTimeout = max(1, requestTimeout)
        self.resourceTimeout = max(self.requestTimeout, resourceTimeout)
        self.maxConnectionsPerHost = max(Self.minimumConnectionsPerHost, maxConnectionsPerHost)
        self.userAgent = userAgent
        self.allowInsecureRedirects = allowInsecureRedirects
        self.maxRedirects = max(0, maxRedirects)
        self.proxy = proxy
        self.bufferLimits = bufferLimits
    }

    /// Derives the configuration from application settings. `proxy` should come from
    /// ``ProxyConfiguration/load(settings:authentication:)``.
    public init(settings: AppSettings, proxy: ProxyConfiguration) {
        let s = settings.sanitized()
        let writeBuffer = s.resources.writeBufferSize
        self.init(
            requestTimeout: s.downloads.connectionTimeoutSeconds,
            maxConnectionsPerHost: s.resources.maxTotalHTTPConnections,
            userAgent: s.downloads.userAgent,
            allowInsecureRedirects: s.downloads.allowInsecureRedirects,
            proxy: proxy,
            bufferLimits: StreamBufferLimits(highWaterMark: max(8 << 20, writeBuffer * 4),
                                             lowWaterMark: max(2 << 20, writeBuffer))
        )
    }

    /// The URLSession configuration: ephemeral, no URL cache, no cookie storage (cookies are
    /// passed explicitly per request), no credential storage, proxy applied.
    func makeSessionConfiguration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = requestTimeout
        c.timeoutIntervalForResource = resourceTimeout
        c.httpMaximumConnectionsPerHost = maxConnectionsPerHost
        c.waitsForConnectivity = false
        c.allowsCellularAccess = true
        c.httpShouldUsePipelining = false
        c.connectionProxyDictionary = proxy.connectionProxyDictionary
        return c
    }
}
