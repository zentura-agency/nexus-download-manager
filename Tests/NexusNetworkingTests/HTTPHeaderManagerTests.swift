import Foundation
import NexusCore
import Testing
@testable import NexusNetworking

@Suite("HTTP header building")
struct HTTPHeaderManagerTests {
    let manager = HTTPHeaderManager(defaultUserAgent: "NexusTest/1.0")
    let url = URL(string: "https://example.com/a.zip")!

    @Test("Always requests identity encoding and sets defaults")
    func identityEncoding() {
        let fields = manager.headerFields(for: HTTPRequestSpec(url: url,
            headers: [HTTPHeader(name: "accept-encoding", value: "gzip, br")]))
        #expect(fields["Accept-Encoding"] == "identity")
        #expect(fields.keys.filter { $0.lowercased() == "accept-encoding" }.count == 1)
        #expect(fields["User-Agent"] == "NexusTest/1.0")
        #expect(fields["Accept"] == "*/*")
        #expect(fields["Range"] == nil)
        #expect(fields["Cookie"] == nil)
        #expect(fields["Authorization"] == nil)
    }

    @Test("Range and If-Range")
    func rangeHeaders() {
        let spec = HTTPRequestSpec(url: url, range: ByteRange(start: 100, end: 199), ifRange: "\"abc\"")
        let fields = manager.headerFields(for: spec)
        #expect(fields["Range"] == "bytes=100-199")
        #expect(fields["If-Range"] == "\"abc\"")
        // If-Range without a range is meaningless and is not sent.
        let noRange = manager.headerFields(for: HTTPRequestSpec(url: url, ifRange: "\"abc\""))
        #expect(noRange["If-Range"] == nil)
    }

    @Test("Hop-by-hop, transport-owned and conditional custom headers are dropped")
    func forbiddenDropped() {
        let custom = ["Connection", "Keep-Alive", "Transfer-Encoding", "Host", "Content-Length", "Range",
                      "If-Range", "If-None-Match", "If-Modified-Since", "Proxy-Authorization", "Upgrade", "TE"]
            .map { HTTPHeader(name: $0, value: "x") } + [HTTPHeader(name: "X-Custom", value: "ok")]
        let fields = manager.headerFields(for: HTTPRequestSpec(url: url, headers: custom))
        let lower = Set(fields.keys.map { $0.lowercased() })
        for header in custom.dropLast() {
            #expect(!lower.contains(header.name.lowercased()), "\(header.name) must be dropped")
        }
        #expect(fields["X-Custom"] == "ok")
    }

    @Test("Header injection is rejected")
    func injection() {
        let fields = manager.headerFields(for: HTTPRequestSpec(url: url, headers: [
            HTTPHeader(name: "X-Evil", value: "a\r\nInjected: 1"),
            HTTPHeader(name: "Bad Name", value: "v"),
        ], cookies: "a=b\r\nX: y"))
        #expect(fields["X-Evil"] == nil)
        #expect(fields["Bad Name"] == nil)
        #expect(fields["Cookie"] == nil)
    }

    @Test("Explicit cookies, credentials, user agent and referrer take precedence")
    func explicitFields() {
        let spec = HTTPRequestSpec(url: url,
                                   headers: [HTTPHeader(name: "cookie", value: "old=1"),
                                             HTTPHeader(name: "User-Agent", value: "Browser/9")],
                                   cookies: "session=abc",
                                   credentials: HTTPCredentials(user: "user", password: "pa:ss"),
                                   referrer: URL(string: "https://example.com/page"))
        let fields = manager.headerFields(for: spec)
        #expect(fields["Cookie"] == "session=abc")
        #expect(fields.keys.filter { $0.lowercased() == "cookie" }.count == 1)
        #expect(fields["Authorization"] == "Basic " + Data("user:pa:ss".utf8).base64EncodedString())
        #expect(fields["User-Agent"] == "Browser/9")
        #expect(fields["Referer"] == "https://example.com/page")

        let request = manager.makeRequest(for: spec, defaultTimeout: 12)
        #expect(request.timeoutInterval == 12)
        #expect(request.httpShouldHandleCookies == false)
        #expect(request.value(forHTTPHeaderField: "accept-encoding") == "identity")
    }

    @Test("Non-HTTP referrers are not sent")
    func referrerScheme() {
        let fields = manager.headerFields(for: HTTPRequestSpec(url: url, referrer: URL(string: "file:///etc/passwd")))
        #expect(fields["Referer"] == nil)
    }

    @Test("Credentials and spec descriptions never contain secrets")
    func redaction() {
        let creds = HTTPCredentials(user: "alice", password: "hunter2")
        #expect(!creds.description.contains("hunter2"))
        #expect(!"\(creds)".contains("alice"))
        let spec = HTTPRequestSpec(url: URL(string: "https://example.com/f?token=secret")!, cookies: "c=1", credentials: creds)
        #expect(!spec.description.contains("secret"))
        #expect(!spec.description.contains("hunter2"))
    }
}

@Suite("Redirect policy")
struct HTTPRedirectPolicyTests {
    func request(_ url: String, cookie: Bool = true) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.setValue("Basic abc", forHTTPHeaderField: "Authorization")
        if cookie { r.setValue("session=1", forHTTPHeaderField: "Cookie") }
        r.setValue("bytes=0-9", forHTTPHeaderField: "Range")
        return r
    }

    @Test("Same-host redirect keeps credentials")
    func sameHost() throws {
        let policy = HTTPRedirectPolicy()
        let next = try policy.redirectRequest(from: URL(string: "https://a.example/x")!,
                                              originalURL: URL(string: "https://a.example/x")!,
                                              proposed: request("https://a.example/y"), hop: 1)
        #expect(next.value(forHTTPHeaderField: "Authorization") == "Basic abc")
        #expect(next.value(forHTTPHeaderField: "Cookie") == "session=1")
    }

    @Test("Cross-host redirect strips Authorization and Cookie but keeps Range")
    func crossHost() throws {
        let policy = HTTPRedirectPolicy()
        let next = try policy.redirectRequest(from: URL(string: "https://a.example/x")!,
                                              originalURL: URL(string: "https://a.example/x")!,
                                              proposed: request("https://cdn.other.example/y"), hop: 1)
        #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(next.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(next.value(forHTTPHeaderField: "Range") == "bytes=0-9")
        // Coming back to the original host from a foreign hop is judged against the original host.
        #expect(!HTTPRedirectPolicy.mustStripCredentials(originalURL: URL(string: "https://a.example/")!,
                                                         currentURL: URL(string: "https://b.example/")!,
                                                         target: URL(string: "https://A.EXAMPLE/z")!))
    }

    @Test("HTTPS to HTTP downgrade is blocked unless allowed, and strips credentials when allowed")
    func downgrade() throws {
        let strict = HTTPRedirectPolicy(allowInsecureRedirects: false)
        #expect(throws: NexusError.self) {
            try strict.redirectRequest(from: URL(string: "https://a.example/x")!, originalURL: URL(string: "https://a.example/x")!,
                                       proposed: request("http://a.example/x"), hop: 1)
        }
        let lenient = HTTPRedirectPolicy(allowInsecureRedirects: true)
        let next = try lenient.redirectRequest(from: URL(string: "https://a.example/x")!, originalURL: URL(string: "https://a.example/x")!,
                                               proposed: request("http://a.example/x"), hop: 1)
        #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(next.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test("Non-HTTP targets and too many hops are rejected")
    func limits() {
        let policy = HTTPRedirectPolicy(maxRedirects: 10)
        #expect(throws: NexusError.unsupportedScheme("file")) {
            try policy.redirectRequest(from: URL(string: "http://a.example/")!, originalURL: URL(string: "http://a.example/")!,
                                       proposed: URLRequest(url: URL(string: "file:///etc/passwd")!), hop: 1)
        }
        #expect(throws: NexusError.tooManyRedirects) {
            try policy.redirectRequest(from: URL(string: "http://a.example/")!, originalURL: URL(string: "http://a.example/")!,
                                       proposed: URLRequest(url: URL(string: "http://a.example/next")!), hop: 11)
        }
        #expect(throws: Never.self) {
            try policy.redirectRequest(from: URL(string: "http://a.example/")!, originalURL: URL(string: "http://a.example/")!,
                                       proposed: URLRequest(url: URL(string: "http://a.example/next")!), hop: 10)
        }
    }
}
