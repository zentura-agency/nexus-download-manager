import Foundation
import NexusCore

/// How a browser download request reached the app.
public enum BrowserRequestOrigin: String, Codable, Sendable, Hashable {
    /// Chrome/Firefox extension via the native messaging host and the IPC socket.
    case nativeMessaging
    /// `nexusdm://add?…` URL (Safari extension or any other application/web page).
    /// Composition roots should treat these like user-pasted URLs (e.g. confirm before starting).
    case urlScheme
}

/// A validated request from a browser to download one URL.
///
/// All fields have been checked by ``BrowserMessageValidator`` or ``NexusURLSchemeCodec``:
/// URLs are http/https/ftp, the file name is sanitized, headers are limited to the
/// allow-list and cookies (if any) are bounded and free of control characters.
public struct BrowserDownloadRequest: Codable, Sendable, Hashable {
    public var url: URL
    public var referrer: URL?
    public var pageURL: URL?
    /// Sanitized single-component file name suggested by the browser.
    public var fileName: String?
    public var mimeType: String?
    /// Size reported by the browser in bytes, when known.
    public var fileSize: Int64?
    /// Allow-listed request headers (User-Agent, Referer, Accept-Language only).
    public var headers: [HTTPHeader]
    /// `Cookie` header value. Present only when the user granted the extension the cookie
    /// permission and the app accepts cookies; never persisted outside the Keychain.
    public var cookies: String?
    public var browser: BrowserKind
    public var extensionVersion: String?
    public var incognito: Bool
    /// True for user-initiated requests (context menu, popup, Safari, URL scheme);
    /// false for automatic captures of browser downloads.
    public var explicit: Bool
    public var origin: BrowserRequestOrigin
    /// Title of the page the request came from (control characters removed); names media files.
    public var pageTitle: String?
    /// The user asked Nexus's site engine to read this page ("Download this video" on a streaming
    /// player of any site). Only together with `explicit`.
    public var siteEngine: Bool?

    public init(url: URL, referrer: URL? = nil, pageURL: URL? = nil, fileName: String? = nil,
                mimeType: String? = nil, fileSize: Int64? = nil, headers: [HTTPHeader] = [],
                cookies: String? = nil, browser: BrowserKind, extensionVersion: String? = nil,
                incognito: Bool = false, explicit: Bool = false, origin: BrowserRequestOrigin = .nativeMessaging,
                pageTitle: String? = nil, siteEngine: Bool? = nil) {
        self.url = url
        self.referrer = referrer
        self.pageURL = pageURL
        self.fileName = fileName
        self.mimeType = mimeType
        self.fileSize = fileSize
        self.headers = headers
        self.cookies = cookies
        self.browser = browser
        self.extensionVersion = extensionVersion
        self.incognito = incognito
        self.explicit = explicit
        self.origin = origin
        self.pageTitle = pageTitle
        self.siteEngine = siteEngine
    }

    /// Lower-cased file extension derived from the suggested file name or the URL path
    /// (`nil` when neither has one).
    public var fileExtension: String? {
        for candidate in [fileName, url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent] {
            guard let name = candidate?.lowercased(), !name.isEmpty, name != "/" else { continue }
            let ext = (name as NSString).pathExtension
            if !ext.isEmpty, ext.count <= 16 { return ext }
        }
        return nil
    }

    /// Value of an allow-listed header (case-insensitive name lookup).
    public func headerValue(_ name: String) -> String? {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// Builds the engine request for this browser request. Cookies are passed through
    /// in the dedicated field (the engine stores them in the Keychain only); the
    /// User-Agent header becomes the request user agent.
    public func makeNewDownloadRequest(destinationDirectory: String? = nil,
                                       startImmediately: Bool = true) -> NewDownloadRequest {
        let source: DownloadSource = origin == .urlScheme ? .urlScheme : .browser
        let forwarded = headers.filter { $0.name.caseInsensitiveCompare("User-Agent") != .orderedSame && !$0.isSensitive }
        let name = fileName.map { FilenameSanitizer.ensureExtension(FilenameSanitizer.sanitize($0), mimeType: mimeType) }
        return NewDownloadRequest(
            url: url,
            source: source,
            fileName: name,
            destinationDirectory: destinationDirectory,
            headers: forwarded,
            cookies: cookies,
            referrer: referrer,
            userAgent: headerValue("User-Agent"),
            startImmediately: startImmediately
        )
    }
}
