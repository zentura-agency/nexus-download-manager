// Nexus Download Manager — Safari Web Extension native handler.
//
// Runs inside the sandboxed app extension (com.nexusdm.NexusDownloadManager.SafariExtension).
// Receives browser.runtime.sendNativeMessage(…) messages from the extension's background
// script and forwards download requests to the app by opening nexusdm://add?… URLs.
//
// Deliberately dependency-free (Foundation, AppKit, SafariServices only): it is compiled
// on its own by the release script (see ../BUILD.txt), not as part of the Swift package.
// The URL format must stay in sync with NexusBrowserBridge.NexusURLSchemeCodec; cookies
// and headers are never put into URLs.
import AppKit
import Foundation
import SafariServices

@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey]
        let reply = NexusSafariMessageRouter(opener: WorkspaceURLOpener()).reply(to: message)
        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}

/// Opens URLs in other applications.
protocol NexusURLOpening {
    func open(_ url: URL) -> Bool
}

struct WorkspaceURLOpener: NexusURLOpening {
    func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
}

/// Validates extension messages and produces protocol responses (version 1).
struct NexusSafariMessageRouter {
    static let protocolVersion = 1
    static let scheme = "nexusdm"
    static let maxURLBytes = 16 * 1024
    static let maxLinkBytes = 32 * 1024
    static let maxURLsPerLink = 50
    static let maxBatchURLs = 1000

    let opener: any NexusURLOpening

    func reply(to message: Any?) -> [String: Any] {
        guard let body = message as? [String: Any] else { return rejected(nil, "invalid", "malformed message") }
        let requestId = validRequestID(body["requestId"])
        guard (body["v"] as? NSNumber)?.intValue == Self.protocolVersion else {
            return rejected(requestId, "invalid", "unsupported protocol version")
        }
        switch body["type"] as? String {
        case "ping":
            return response("pong", requestId, ["appVersion": appVersion])
        case "getConfig":
            // Safari cannot intercept downloads; capture stays off, media listing stays on.
            let config: [String: Any] = [
                "enabled": true, "captureEnabled": false, "capturedExtensions": [String](),
                "excludedDomains": [String](), "excludedExtensions": [String](), "minimumCaptureSize": 0,
                "detectMedia": true, "acceptCookies": false,
            ]
            return response("config", requestId, ["config": config])
        case "download":
            return download(body, requestId)
        case "downloadBatch":
            return downloadBatch(body, requestId)
        case "openApp":
            guard let url = URL(string: "\(Self.scheme)://open") else { return rejected(requestId, "error", "cannot build link") }
            return opener.open(url) ? accepted(requestId) : rejected(requestId, "app-unavailable", "Nexus could not be opened")
        case "media":
            // Media is listed in the Safari popup only; nothing is sent to the app automatically.
            return accepted(requestId)
        default:
            return rejected(requestId, "invalid", "unknown message type")
        }
    }

    // MARK: - Requests

    private func download(_ body: [String: Any], _ requestId: String?) -> [String: Any] {
        guard let url = networkURL(body["url"]) else { return rejected(requestId, "invalid", "invalid url") }
        var items: [(String, String)] = [("url", url)]
        if let referrer = networkURL(body["referrer"]) { items.append(("referrer", referrer)) }
        if let page = networkURL(body["pageURL"]) { items.append(("page", page)) }
        if let name = fileName(body["filename"]) { items.append(("filename", name)) }
        if let mime = mimeType(body["mimeType"]) { items.append(("mime", mime)) }
        if let size = (body["fileSize"] as? NSNumber)?.int64Value, size >= 0 { items.append(("size", String(size))) }
        items.append(("browser", "safari"))
        guard let link = addLink(items) else { return rejected(requestId, "invalid", "link too long") }
        return opener.open(link) ? accepted(requestId) : rejected(requestId, "app-unavailable", "Nexus could not be opened")
    }

    private func downloadBatch(_ body: [String: Any], _ requestId: String?) -> [String: Any] {
        guard let raw = body["urls"] as? [Any], !raw.isEmpty, raw.count <= Self.maxBatchURLs else {
            return rejected(requestId, "invalid", "invalid urls")
        }
        var seen = Set<String>()
        let urls = raw.compactMap { networkURL($0) }.filter { seen.insert($0).inserted }
        guard !urls.isEmpty else { return rejected(requestId, "invalid", "no valid urls") }
        let referrer = networkURL(body["referrer"])
        var links: [URL] = []
        var chunk: [String] = []
        func flush() -> Bool {
            guard !chunk.isEmpty else { return true }
            var items = chunk.map { ("url", $0) }
            if let referrer { items.append(("referrer", referrer)) }
            items.append(("browser", "safari"))
            guard let link = addLink(items) else { return false }
            links.append(link)
            chunk.removeAll()
            return true
        }
        for url in urls {
            let projected = chunk.reduce(url.utf8.count * 3) { $0 + $1.utf8.count * 3 + 5 }
            if chunk.count >= Self.maxURLsPerLink || projected > Self.maxLinkBytes - 1024 {
                guard flush() else { return rejected(requestId, "invalid", "link too long") }
            }
            chunk.append(url)
        }
        guard flush() else { return rejected(requestId, "invalid", "link too long") }
        for link in links where !opener.open(link) {
            return rejected(requestId, "app-unavailable", "Nexus could not be opened")
        }
        return accepted(requestId)
    }

    // MARK: - Validation

    private func networkURL(_ value: Any?) -> String? {
        guard let raw = value as? String, !raw.isEmpty, raw.utf8.count <= Self.maxURLBytes,
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              ["http", "https", "ftp"].contains(scheme), let host = url.host, !host.isEmpty else { return nil }
        return url.absoluteString
    }

    private func fileName(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let last = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? raw
        let cleaned = String(String.UnicodeScalarView(last.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0 != ":"
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        var name = cleaned
        while name.hasPrefix(".") { name.removeFirst() }
        guard !name.isEmpty else { return nil }
        return String(name.prefix(255))
    }

    private func mimeType(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let essence = (raw.split(separator: ";").first.map(String.init) ?? raw).trimmingCharacters(in: .whitespaces).lowercased()
        let token = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789!#$&^_.+-")
        let parts = essence.split(separator: "/", omittingEmptySubsequences: false)
        guard essence.count <= 255, parts.count == 2,
              parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy { token.contains($0) } }) else { return nil }
        return essence
    }

    private func validRequestID(_ value: Any?) -> String? {
        guard let raw = value as? String, !raw.isEmpty, raw.utf8.count <= 64 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:")
        return raw.unicodeScalars.allSatisfy { allowed.contains($0) } ? raw : nil
    }

    /// Strict query encoding (RFC 3986 unreserved characters only).
    private func addLink(_ items: [(String, String)]) -> URL? {
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var parts: [String] = []
        for (name, value) in items {
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
            parts.append("\(name)=\(encoded)")
        }
        let string = "\(Self.scheme)://add?" + parts.joined(separator: "&")
        guard string.utf8.count <= Self.maxLinkBytes else { return nil }
        return URL(string: string)
    }

    // MARK: - Responses

    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "unknown"
    }

    private func response(_ type: String, _ requestId: String?, _ fields: [String: Any] = [:]) -> [String: Any] {
        var out: [String: Any] = ["v": Self.protocolVersion, "type": type]
        if let requestId { out["requestId"] = requestId }
        for (key, value) in fields { out[key] = value }
        return out
    }

    private func accepted(_ requestId: String?) -> [String: Any] {
        response("accepted", requestId, ["downloadIDs": [String]()])
    }

    private func rejected(_ requestId: String?, _ reason: String, _ message: String) -> [String: Any] {
        response("rejected", requestId, ["reason": reason, "message": message])
    }
}
