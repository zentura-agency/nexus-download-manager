import Foundation
import NexusCore

/// Reads a web page (at most 8 MiB of HTML, 20 s per request) and lists its file links with
/// ``PageLinkExtractor``. Its own ephemeral session: no cookies, no cache, http(s) only.
final class PageLinkGrabber: PageLinkGrabbing, @unchecked Sendable {
    private let userAgent: @Sendable () async -> String
    private let session: URLSession

    init(userAgent: @escaping @Sendable () async -> String) {
        self.userAgent = userAgent
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        session = URLSession(configuration: config)
    }

    func fileLinks(onPage url: URL) async throws -> (pageURL: URL, links: [URL]) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw NexusError.invalidURL(url.absoluteString)
        }
        var request = URLRequest(url: url)
        let agent = await userAgent()
        request.setValue(agent.isEmpty ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15" : agent,
                         forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw NexusError.network("No answer from the server", retryable: true) }
        guard (200..<300).contains(http.statusCode) else { throw NexusError.httpStatus(http.statusCode) }
        let finalURL = http.url ?? url
        guard ["http", "https"].contains(finalURL.scheme?.lowercased() ?? "") else { throw NexusError.invalidURL(finalURL.absoluteString) }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if !type.isEmpty, !type.contains("html"), !type.contains("text/plain") {
            throw NexusError.unsupported("This address is a file (\(type.split(separator: ";").first.map(String.init) ?? type)), not a page with links. Download it with New Download.")
        }
        var data = Data()
        data.reserveCapacity(64 << 10)
        for try await byte in bytes {
            data.append(byte)
            if data.count >= PageLinkExtractor.maxPageBytes { break }
        }
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return (finalURL, PageLinkExtractor.fileLinks(inHTML: html, pageURL: finalURL))
    }
}
