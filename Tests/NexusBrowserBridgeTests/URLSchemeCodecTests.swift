import Foundation
import NexusCore
import Testing
@testable import NexusBrowserBridge

@Suite("nexusdm:// URL scheme codec")
struct URLSchemeCodecTests {
    private func url(_ s: String) throws -> URL { try #require(URL(string: s)) }

    @Test("Single request round trip keeps every field except cookies and headers")
    func roundTrip() throws {
        let original = BrowserDownloadRequest(
            url: try url("https://cdn.example.com/a%20b/file.zip?sig=a&b=c+d#frag"),
            referrer: try url("https://example.com/page?x=1"), pageURL: try url("https://example.com/page"),
            fileName: "Report & Summary=1.zip", mimeType: "application/zip", fileSize: 12_345,
            headers: [HTTPHeader(name: "User-Agent", value: "UA")], cookies: "secret=1",
            browser: .safari, explicit: true, origin: .urlScheme)
        let link = try NexusURLSchemeCodec.encode(original)
        #expect(link.scheme == "nexusdm")
        #expect(link.host == "add")
        #expect(!link.absoluteString.contains("secret"))
        guard case .add(let decoded) = try NexusURLSchemeCodec.decode(link) else {
            Issue.record("expected add")
            return
        }
        var expected = original
        expected.cookies = nil
        expected.headers = []
        #expect(decoded == expected)
    }

    @Test("Generic links with only url= decode as explicit Safari requests")
    func generic() throws {
        let action = try NexusURLSchemeCodec.decode(try url("nexusdm://add?url=https%3A%2F%2Fexample.com%2Fa.iso"))
        guard case .add(let r) = action else { Issue.record("expected add"); return }
        #expect(r.url.absoluteString == "https://example.com/a.iso")
        #expect(r.explicit)
        #expect(r.origin == .urlScheme)
        #expect(r.browser == .safari)
        #expect(r.cookies == nil)
    }

    @Test("Cookie parameters are ignored")
    func cookiesIgnored() throws {
        let action = try NexusURLSchemeCodec.decode(try url("nexusdm://add?url=https%3A%2F%2Fe.com%2Fa&cookies=a%3Db&cookie=c"))
        guard case .add(let r) = action else { Issue.record("expected add"); return }
        #expect(r.cookies == nil)
        #expect(r.headers.isEmpty)
    }

    @Test("Several url parameters produce a batch; encodeBatch round trips")
    func batch() throws {
        let urls = [try url("https://e.com/1.zip"), try url("https://e.com/2.zip")]
        let link = try NexusURLSchemeCodec.encodeBatch(urls: urls, referrer: try url("https://e.com/"), browser: .chrome)
        guard case .addBatch(let requests) = try NexusURLSchemeCodec.decode(link) else { Issue.record("expected batch"); return }
        #expect(requests.map(\.url) == urls)
        #expect(requests.allSatisfy { $0.browser == .chrome && $0.referrer?.absoluteString == "https://e.com/" })
    }

    @Test("open action")
    func open() throws {
        #expect(try NexusURLSchemeCodec.decode(NexusURLSchemeCodec.openURL) == .open)
        #expect(try NexusURLSchemeCodec.decode(try url("NEXUSDM://open")) == .open)
    }

    @Test("Unknown schemes, actions and invalid URLs are rejected", arguments: [
        "https://add?url=https%3A%2F%2Fe.com%2Fa",
        "nexusdm://delete?url=https%3A%2F%2Fe.com%2Fa",
        "nexusdm://add",
        "nexusdm://add?url=",
        "nexusdm://add?url=file%3A%2F%2F%2Fetc%2Fpasswd",
        "nexusdm://add?url=javascript%3Aalert(1)",
        "nexusdm://add?url=e.com%2Fno-scheme",
        "nexusdm://add/extra?url=https%3A%2F%2Fe.com%2Fa",
        "nexusdm://user@add?url=https%3A%2F%2Fe.com%2Fa",
        "nexusdm://add?url=https%3A%2F%2Fe.com%2Fa&browser=netscape",
        "nexusdm://add?url=https%3A%2F%2Fe.com%2Fa&size=-4",
        "nexusdm://add?url=https%3A%2F%2Fe.com%2Fa&size=abc",
        "nexusdm://add?url=https%3A%2F%2Fe.com%2Fa&filename=a&filename=b",
        "nexusdm:add?url=https%3A%2F%2Fe.com%2Fa",
    ])
    func rejections(_ link: String) throws {
        let parsed = try url(link)
        #expect(throws: NexusError.self) { try NexusURLSchemeCodec.decode(parsed) }
    }

    @Test("File names from links are sanitized")
    func sanitizedName() throws {
        let action = try NexusURLSchemeCodec.decode(try url("nexusdm://add?url=https%3A%2F%2Fe.com%2Fa&filename=..%2F..%2F.hidden%2Fevil.sh"))
        guard case .add(let r) = action else { Issue.record("expected add"); return }
        #expect(r.fileName == "evil.sh")
    }
}
