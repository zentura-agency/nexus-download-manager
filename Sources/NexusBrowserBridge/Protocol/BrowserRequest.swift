import Foundation
import NexusCore

/// "Download all links" request: a list of validated URLs from one page.
public struct BrowserBatchRequest: Codable, Sendable, Hashable {
    public var urls: [URL]
    public var referrer: URL?
    public var pageURL: URL?
    public var incognito: Bool
    /// Number of URLs dropped by validation (non-network schemes, malformed, duplicates).
    public var droppedCount: Int

    public init(urls: [URL], referrer: URL? = nil, pageURL: URL? = nil, incognito: Bool = false, droppedCount: Int = 0) {
        self.urls = urls
        self.referrer = referrer
        self.pageURL = pageURL
        self.incognito = incognito
        self.droppedCount = droppedCount
    }

    /// One explicit download request per URL.
    public func downloadRequests(browser: BrowserKind, extensionVersion: String?) -> [BrowserDownloadRequest] {
        urls.map {
            BrowserDownloadRequest(url: $0, referrer: referrer ?? pageURL, pageURL: pageURL, browser: browser,
                                   extensionVersion: extensionVersion, incognito: incognito, explicit: true)
        }
    }
}

/// Media candidates detected by an extension on one tab.
public struct BrowserMediaReport: Codable, Sendable, Hashable {
    public var pageURL: URL?
    public var pageTitle: String?
    public var candidates: [MediaCandidate]

    public init(pageURL: URL?, pageTitle: String?, candidates: [MediaCandidate]) {
        self.pageURL = pageURL
        self.pageTitle = pageTitle
        self.candidates = candidates
    }
}

/// A validated request from a browser extension.
public enum BrowserRequest: Sendable, Hashable {
    case ping
    case getConfig
    case download(BrowserDownloadRequest)
    case downloadBatch(BrowserBatchRequest)
    case media(BrowserMediaReport)
    case openApp

    public var type: BrowserMessageType {
        switch self {
        case .ping: return .ping
        case .getConfig: return .getConfig
        case .download: return .download
        case .downloadBatch: return .downloadBatch
        case .media: return .media
        case .openApp: return .openApp
        }
    }
}

/// A validated request together with its envelope fields.
public struct BrowserRequestMessage: Sendable, Hashable {
    public var version: Int
    /// Correlation id chosen by the extension, echoed in the response.
    public var requestId: String?
    public var browser: BrowserKind
    public var extensionVersion: String?
    public var request: BrowserRequest

    public init(version: Int = BrowserProtocolLimits.protocolVersion, requestId: String?, browser: BrowserKind,
                extensionVersion: String?, request: BrowserRequest) {
        self.version = version
        self.requestId = requestId
        self.browser = browser
        self.extensionVersion = extensionVersion
        self.request = request
    }
}
