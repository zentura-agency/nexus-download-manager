import Foundation
import NexusCore

/// An action requested through the `nexusdm://` URL scheme.
public enum NexusURLSchemeAction: Sendable, Hashable {
    /// `nexusdm://add?url=…[&referrer=…&page=…&filename=…&mime=…&size=…&browser=…]`
    case add(BrowserDownloadRequest)
    /// `nexusdm://add?url=…&url=…` (several `url` parameters).
    case addBatch([BrowserDownloadRequest])
    /// `nexusdm://open`
    case open
}

/// Encodes and decodes `nexusdm://` URLs (Safari extension handler, other apps, web links).
///
/// Cookies are never encoded and any cookie parameter is ignored on decode: URLs can be
/// logged, shared and opened by any page, so they must not carry session credentials.
/// Requests decoded from a URL are always `explicit` with origin ``BrowserRequestOrigin/urlScheme``.
public enum NexusURLSchemeCodec {
    public static let scheme = AppPaths.urlScheme
    public static let addAction = "add"
    public static let openAction = "open"
    /// Maximum total URL length accepted.
    public static let maxURLBytes = 64 * 1024
    /// Maximum number of `url` parameters in one URL.
    public static let maxURLsPerLink = 200

    /// `nexusdm://open`
    public static var openURL: URL {
        var c = URLComponents()
        c.scheme = scheme
        c.host = openAction
        return c.url ?? URL(fileURLWithPath: "/")
    }

    /// Builds `nexusdm://add?…` for one request (cookies and headers are never included).
    public static func encode(_ request: BrowserDownloadRequest) throws -> URL {
        var items: [(String, String)] = [("url", request.url.absoluteString)]
        if let r = request.referrer { items.append(("referrer", r.absoluteString)) }
        if let p = request.pageURL { items.append(("page", p.absoluteString)) }
        if let f = request.fileName { items.append(("filename", f)) }
        if let m = request.mimeType { items.append(("mime", m)) }
        if let s = request.fileSize { items.append(("size", String(s))) }
        items.append(("browser", request.browser.rawValue))
        return try build(items)
    }

    /// Builds `nexusdm://add?url=…&url=…` for several URLs.
    public static func encodeBatch(urls: [URL], referrer: URL? = nil, browser: BrowserKind = .safari) throws -> URL {
        guard !urls.isEmpty, urls.count <= maxURLsPerLink else { throw NexusError.invalidArgument("invalid URL count") }
        var items = urls.map { ("url", $0.absoluteString) }
        if let referrer { items.append(("referrer", referrer.absoluteString)) }
        items.append(("browser", browser.rawValue))
        return try build(items)
    }

    /// Parses and validates a `nexusdm://` URL.
    /// - Throws: ``NexusError/unsupportedScheme(_:)``, ``NexusError/unsupported(_:)`` for unknown
    ///   actions, ``NexusError/invalidURL(_:)`` / ``NexusError/invalidArgument(_:)`` for bad parameters.
    public static func decode(_ url: URL) throws -> NexusURLSchemeAction {
        guard url.absoluteString.utf8.count <= maxURLBytes else { throw NexusError.invalidURL("link too long") }
        guard url.scheme?.lowercased() == scheme else { throw NexusError.unsupportedScheme(url.scheme ?? "") }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let action = components.host?.lowercased() else {
            throw NexusError.unsupported("missing action")
        }
        guard components.path.isEmpty || components.path == "/" else { throw NexusError.unsupported("unknown action path") }
        guard components.user == nil, components.password == nil, components.port == nil else {
            throw NexusError.invalidURL("unexpected authority")
        }
        switch action {
        case openAction:
            return .open
        case addAction:
            return try decodeAdd(components.queryItems ?? [])
        default:
            throw NexusError.unsupported("unknown action")
        }
    }

    private static func decodeAdd(_ items: [URLQueryItem]) throws -> NexusURLSchemeAction {
        func single(_ name: String) throws -> String? {
            let values = items.filter { $0.name == name }.compactMap(\.value)
            guard values.count <= 1 else { throw NexusError.invalidArgument("duplicate \(name)") }
            return values.first.flatMap { $0.isEmpty ? nil : $0 }
        }
        let rawURLs = items.filter { $0.name == "url" }.compactMap(\.value).filter { !$0.isEmpty }
        guard !rawURLs.isEmpty else { throw NexusError.invalidURL("missing url") }
        guard rawURLs.count <= maxURLsPerLink else { throw NexusError.invalidArgument("too many urls") }
        let urls: [URL]
        let referrer: URL?
        let pageURL: URL?
        let fileName: String?
        let mimeType: String?
        let fileSize: Int64?
        do {
            urls = try rawURLs.map { try BrowserMessageValidator.validatedDownloadURL($0, field: "url") }
            referrer = try BrowserMessageValidator.optionalContextURL(try single("referrer"), field: "referrer")
            pageURL = try BrowserMessageValidator.optionalContextURL(try single("page"), field: "page")
            fileName = try BrowserMessageValidator.validatedFileName(try single("filename"))
            mimeType = try BrowserMessageValidator.validatedMimeType(try single("mime"))
            fileSize = try single("size").map { raw in
                guard let n = Int64(raw) else { throw BrowserMessageRejection(reason: "invalid size") }
                return n
            }.flatMap { try BrowserMessageValidator.validatedSize($0) }
        } catch let rejection as BrowserMessageRejection {
            throw NexusError.invalidURL(rejection.reason)
        }
        let browser: BrowserKind
        if let name = try single("browser") {
            guard let kind = BrowserKind(rawValue: name.lowercased()) else { throw NexusError.invalidArgument("unknown browser") }
            browser = kind
        } else {
            browser = .safari
        }
        let requests = urls.map {
            BrowserDownloadRequest(url: $0, referrer: referrer, pageURL: pageURL,
                                   fileName: urls.count == 1 ? fileName : nil,
                                   mimeType: urls.count == 1 ? mimeType : nil,
                                   fileSize: urls.count == 1 ? fileSize : nil,
                                   browser: browser, explicit: true, origin: .urlScheme)
        }
        if requests.count == 1, let only = requests.first { return .add(only) }
        return .addBatch(requests)
    }

    /// Strict query encoding: only RFC 3986 unreserved characters are left unescaped,
    /// so `&`, `=`, `+`, `#` inside values can never alter the parameter structure.
    private static let unreserved = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    private static func build(_ items: [(String, String)]) throws -> URL {
        let query = try items.map { name, value -> String in
            guard let v = value.addingPercentEncoding(withAllowedCharacters: unreserved) else {
                throw NexusError.invalidArgument("unencodable \(name)")
            }
            return "\(name)=\(v)"
        }.joined(separator: "&")
        let string = "\(scheme)://\(addAction)?\(query)"
        guard string.utf8.count <= maxURLBytes, let url = URL(string: string) else {
            throw NexusError.invalidURL("link too long")
        }
        return url
    }
}
