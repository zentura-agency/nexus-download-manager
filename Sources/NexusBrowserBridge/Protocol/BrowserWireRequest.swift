import Foundation

/// Request message types understood by the app.
public enum BrowserMessageType: String, Codable, Sendable, CaseIterable, Hashable {
    case ping
    case getConfig
    case download
    case downloadBatch
    case media
    case openApp
}

/// A media candidate as reported by an extension (unvalidated).
public struct BrowserWireMediaCandidate: Codable, Sendable, Hashable {
    public var url: String?
    public var mime: String?
    public var size: Int64?

    public init(url: String?, mime: String? = nil, size: Int64? = nil) {
        self.url = url
        self.mime = mime
        self.size = size
    }
}

/// Raw JSON shape of a request sent by the browser extensions (protocol version 1).
///
/// Every field is optional at this level; ``BrowserMessageValidator`` turns a wire
/// request into a validated ``BrowserRequestMessage`` or rejects it. The same type is
/// used by clients (tests, tools) to build requests.
///
/// ```json
/// {"v":1,"type":"download","requestId":"r1","browser":"chrome","extensionVersion":"1.0.0",
///  "url":"https://example.com/file.zip","referrer":"https://example.com/","pageURL":"https://example.com/",
///  "filename":"file.zip","mimeType":"application/zip","fileSize":1048576,
///  "headers":{"User-Agent":"…"},"cookies":null,"incognito":false,"explicit":false}
/// ```
public struct BrowserWireRequest: Codable, Sendable, Hashable {
    public var v: Int?
    public var type: String?
    public var requestId: String?
    public var browser: String?
    public var extensionVersion: String?
    // download
    public var url: String?
    public var referrer: String?
    public var pageURL: String?
    public var filename: String?
    public var mimeType: String?
    public var fileSize: Int64?
    public var headers: [String: String]?
    public var cookies: String?
    public var incognito: Bool?
    public var explicit: Bool?
    /// Read this page with the site engine (explicit requests only).
    public var siteEngine: Bool?
    // downloadBatch
    public var urls: [String]?
    // media
    public var pageTitle: String?
    public var candidates: [BrowserWireMediaCandidate]?

    public init(v: Int? = BrowserProtocolLimits.protocolVersion, type: String?, requestId: String? = nil,
                browser: String?, extensionVersion: String? = nil, url: String? = nil, referrer: String? = nil,
                pageURL: String? = nil, filename: String? = nil, mimeType: String? = nil, fileSize: Int64? = nil,
                headers: [String: String]? = nil, cookies: String? = nil, incognito: Bool? = nil,
                explicit: Bool? = nil, urls: [String]? = nil, pageTitle: String? = nil,
                candidates: [BrowserWireMediaCandidate]? = nil) {
        self.v = v
        self.type = type
        self.requestId = requestId
        self.browser = browser
        self.extensionVersion = extensionVersion
        self.url = url
        self.referrer = referrer
        self.pageURL = pageURL
        self.filename = filename
        self.mimeType = mimeType
        self.fileSize = fileSize
        self.headers = headers
        self.cookies = cookies
        self.incognito = incognito
        self.explicit = explicit
        self.urls = urls
        self.pageTitle = pageTitle
        self.candidates = candidates
    }

    /// JSON encoding of this request (compact, no escaping of slashes).
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
