import Foundation

/// Hard limits applied to everything received from browser extensions, the native
/// messaging host and the `nexusdm://` URL scheme. Every value that crosses the
/// browser trust boundary is checked against these before it reaches the app.
public enum BrowserProtocolLimits {
    /// Current protocol version (`"v"` field of every message).
    public static let protocolVersion = 1
    /// Maximum size of one framed message (native messaging and IPC), in bytes.
    public static let maxMessageBytes = 1 << 20
    /// Maximum length of a single URL string (UTF-8 bytes).
    public static let maxURLBytes = 16 * 1024
    /// Maximum length of a `Cookie` header value forwarded by the extension.
    public static let maxCookieBytes = 8 * 1024
    /// Maximum length of a file name suggested by the browser (before sanitizing).
    public static let maxFileNameBytes = 1024
    /// Maximum length of a MIME type string.
    public static let maxMimeTypeBytes = 255
    /// Maximum number of forwarded request headers.
    public static let maxHeaderCount = 8
    /// Maximum length of a forwarded header value.
    public static let maxHeaderValueBytes = 2048
    /// Maximum number of URLs in a `downloadBatch` request.
    public static let maxBatchURLs = 1000
    /// Maximum number of media candidates in a single `media` report.
    public static let maxMediaCandidates = 100
    /// Maximum length of a page title.
    public static let maxPageTitleBytes = 1024
    /// Maximum length of the correlation id echoed back in responses.
    public static let maxRequestIDBytes = 64
    /// Maximum length of the extension version string.
    public static let maxExtensionVersionBytes = 32
    /// Upper bound accepted for a reported file size (1 PiB).
    public static let maxReportedFileSize: Int64 = 1 << 50

    /// Request headers the extension may forward (lower-cased). `Authorization`,
    /// `Cookie` and every other header are rejected; cookies travel in the dedicated
    /// `cookies` field and only when the user granted the cookie permission.
    public static let allowedHeaderNames: [String: String] = [
        "user-agent": "User-Agent",
        "referer": "Referer",
        "accept-language": "Accept-Language",
    ]
}
