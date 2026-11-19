import Foundation
import NexusCore
import Testing
@testable import NexusBrowserBridge

@Suite("Browser message decoding and validation")
struct MessageValidationTests {
    private func decode(_ json: String) throws -> BrowserRequestMessage {
        try BrowserMessageValidator.decode(Data(json.utf8))
    }

    private func rejection(_ json: String) -> BrowserMessageRejection? {
        do {
            _ = try decode(json)
            return nil
        } catch let r as BrowserMessageRejection {
            return r
        } catch {
            return BrowserMessageRejection(reason: "unexpected \(error)")
        }
    }

    @Test("Ping, getConfig and openApp decode with envelope fields")
    func simpleTypes() throws {
        let ping = try decode(#"{"v":1,"type":"ping","requestId":"abc-1","browser":"firefox","extensionVersion":"1.2.3"}"#)
        #expect(ping.request == .ping)
        #expect(ping.browser == .firefox)
        #expect(ping.requestId == "abc-1")
        #expect(ping.extensionVersion == "1.2.3")
        #expect(try decode(#"{"v":1,"type":"getConfig","browser":"chrome"}"#).request == .getConfig)
        #expect(try decode(#"{"v":1,"type":"openApp","browser":"safari"}"#).request == .openApp)
    }

    @Test("Full download request is validated and normalized")
    func download() throws {
        let json = """
        {"v":1,"type":"download","requestId":"r1","browser":"chrome","extensionVersion":"1.0.0",
         "url":"https://cdn.example.com/files/My%20App.dmg","referrer":"https://example.com/downloads",
         "pageURL":"about:blank","filename":"../../etc/My App.dmg","mimeType":"Application/X-Apple-Diskimage; foo=bar",
         "fileSize":1048576,"headers":{"user-agent":"UA/1","Accept-Language":"en-US","referer":"https://example.com/"},
         "cookies":"session=abc; theme=dark","incognito":false,"explicit":true,"unknownField":42}
        """
        let message = try decode(json)
        guard case .download(let d) = message.request else {
            Issue.record("expected download")
            return
        }
        #expect(d.url.absoluteString == "https://cdn.example.com/files/My%20App.dmg")
        #expect(d.referrer?.absoluteString == "https://example.com/downloads")
        #expect(d.pageURL == nil) // non-network context URLs are dropped
        #expect(d.fileName == "My App.dmg")
        #expect(d.mimeType == "application/x-apple-diskimage")
        #expect(d.fileSize == 1_048_576)
        #expect(d.headers.map(\.name) == ["Accept-Language", "Referer", "User-Agent"])
        #expect(d.cookies == "session=abc; theme=dark")
        #expect(d.explicit)
        #expect(!d.incognito)
        #expect(d.browser == .chrome)
        #expect(d.fileExtension == "dmg")
    }

    @Test("Oversized messages and fields are rejected")
    func oversize() throws {
        let big = Data(count: BrowserProtocolLimits.maxMessageBytes + 1)
        #expect(throws: BrowserMessageRejection.self) { try BrowserMessageValidator.decode(big) }

        let longURL = "https://example.com/" + String(repeating: "a", count: BrowserProtocolLimits.maxURLBytes)
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome","url":"\#(longURL)"}"#)?.reason == "url too long")

        let longName = String(repeating: "n", count: BrowserProtocolLimits.maxFileNameBytes + 1)
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","filename":"\#(longName)"}"#) != nil)

        let manyURLs = (0...BrowserProtocolLimits.maxBatchURLs).map { "\"https://e.com/\($0)\"" }.joined(separator: ",")
        #expect(rejection(#"{"v":1,"type":"downloadBatch","browser":"chrome","urls":[\#(manyURLs)]}"#)?.reason == "too many urls")
    }

    @Test("Non-network URL schemes are rejected", arguments: [
        "file:///etc/passwd", "javascript:alert(1)", "data:text/plain,hi", "blob:https://e.com/1",
        "chrome://settings", "magnet:?xt=urn:btih:abc", "example.com/no-scheme", "https://", "http://bad host/",
    ])
    func badSchemes(url: String) {
        let json = #"{"v":1,"type":"download","browser":"chrome","url":"\#(url)"}"#
        #expect(rejection(json) != nil)
    }

    @Test("FTP and HTTP URLs are accepted")
    func goodSchemes() throws {
        for url in ["ftp://ftp.example.com/pub/a.iso", "http://127.0.0.1:8080/a.zip", "https://[::1]/a"] {
            let m = try decode(#"{"v":1,"type":"download","browser":"chrome","url":"\#(url)"}"#)
            guard case .download(let d) = m.request else { Issue.record("expected download"); continue }
            #expect(d.url.absoluteString == url)
        }
    }

    @Test("Only User-Agent, Referer and Accept-Language headers are accepted")
    func headerAllowList() {
        for header in ["Authorization", "Cookie", "cookie", "Proxy-Authorization", "X-Custom", "Host"] {
            let json = #"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","headers":{"\#(header)":"x"}}"#
            #expect(rejection(json)?.reason == "header not allowed", "\(header) must be rejected")
        }
        let crlf = #"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","headers":{"User-Agent":"a\r\nCookie: x"}}"#
        #expect(rejection(crlf)?.reason == "invalid header value")
        let dup = #"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","headers":{"User-Agent":"a","user-agent":"b"}}"#
        #expect(rejection(dup)?.reason == "duplicate header")
    }

    @Test("Cookies are limited to 8 KiB without control characters")
    func cookieLimit() throws {
        let ok = String(repeating: "c", count: BrowserProtocolLimits.maxCookieBytes)
        let m = try decode(#"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","cookies":"\#(ok)"}"#)
        guard case .download(let d) = m.request else { Issue.record("expected download"); return }
        #expect(d.cookies?.utf8.count == BrowserProtocolLimits.maxCookieBytes)

        let tooBig = ok + "c"
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","cookies":"\#(tooBig)"}"#)?.reason == "cookies too large")
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","cookies":"a=b\nX: y"}"#)?.reason == "invalid cookies")
    }

    @Test("Unknown types, versions and browsers are rejected; requestId is echoed when valid")
    func envelopeRejections() {
        let unknown = rejection(#"{"v":1,"type":"deleteEverything","requestId":"r9","browser":"chrome"}"#)
        #expect(unknown?.reason == "unknown message type")
        #expect(unknown?.requestId == "r9")
        #expect(rejection(#"{"v":2,"type":"ping","browser":"chrome"}"#)?.reason == "unsupported protocol version 2")
        #expect(rejection(#"{"type":"ping","browser":"chrome"}"#)?.reason == "missing protocol version")
        #expect(rejection(#"{"v":1,"type":"ping","browser":"opera"}"#)?.reason == "unknown browser")
        #expect(rejection(#"{"v":1,"type":"ping","browser":"chrome","requestId":"<script>"}"#)?.reason == "invalid requestId")
        #expect(rejection(#"{"v":1,"type":"ping","browser":"chrome","extensionVersion":"1.0; rm -rf"}"#) != nil)
        #expect(rejection("not json")?.reason == "malformed message")
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome","url":42}"#)?.reason == "malformed message")
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome"}"#)?.reason == "missing url")
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","fileSize":-1}"#)?.reason == "invalid fileSize")
        #expect(rejection(#"{"v":1,"type":"download","browser":"chrome","url":"https://e.com/a","mimeType":"not a mime"}"#)?.reason == "invalid mimeType")
    }

    @Test("Batch requests drop invalid and duplicate URLs")
    func batch() throws {
        let json = #"{"v":1,"type":"downloadBatch","browser":"firefox","urls":["https://e.com/a.zip","javascript:x","https://e.com/a.zip","http://e.com/b.pdf"],"referrer":"https://e.com/"}"#
        let m = try decode(json)
        guard case .downloadBatch(let b) = m.request else { Issue.record("expected batch"); return }
        #expect(b.urls.map(\.absoluteString) == ["https://e.com/a.zip", "http://e.com/b.pdf"])
        #expect(b.droppedCount == 2)
        let requests = b.downloadRequests(browser: .firefox, extensionVersion: "1")
        #expect(requests.allSatisfy { $0.explicit && $0.referrer?.absoluteString == "https://e.com/" })
        #expect(rejection(#"{"v":1,"type":"downloadBatch","browser":"firefox","urls":["mailto:a@b.c"]}"#)?.reason == "no valid urls")
    }

    @Test("Media reports are classified and bounded")
    func media() throws {
        let json = """
        {"v":1,"type":"media","browser":"chrome","pageURL":"https://video.example.com/watch","pageTitle":"A\\u0000 Title",
         "candidates":[{"url":"https://cdn.example.com/master.m3u8"},{"url":"https://cdn.example.com/a.mpd","mime":"application/dash+xml"},
                       {"url":"https://cdn.example.com/song","mime":"audio/mpeg","size":100},{"url":"blob:https://x/1"},
                       {"url":"https://cdn.example.com/clip.mp4","mime":"video/mp4"}]}
        """
        let m = try decode(json)
        guard case .media(let report) = m.request else { Issue.record("expected media"); return }
        #expect(report.pageTitle == "A Title")
        #expect(report.candidates.map(\.kind) == [.hls, .dash, .directAudio, .directVideo])
        #expect(report.candidates[2].sizeBytes == 100)
        let many = (0...BrowserProtocolLimits.maxMediaCandidates).map { #"{"url":"https://e.com/\#($0).mp4"}"# }.joined(separator: ",")
        #expect(rejection(#"{"v":1,"type":"media","browser":"chrome","candidates":[\#(many)]}"#)?.reason == "too many media candidates")
    }

    @Test("Responses round-trip through JSON")
    func responses() throws {
        let id = UUID()
        let cases: [BrowserResponse] = [
            .pong(appVersion: "1.0.0"),
            .config(BrowserConfigPayload(settings: BrowserSettings(), browserEnabled: true)),
            .accepted(downloadIDs: [id]),
            .accepted(downloadIDs: []),
            .rejected(reason: .appUnavailable, message: "down"),
            .rejected(reason: .excluded, message: nil),
            .error(message: "boom"),
        ]
        for response in cases {
            let message = BrowserResponseMessage(requestId: "r1", response: response)
            let decoded = try BrowserResponseMessage.decode(try message.encoded())
            #expect(decoded == message)
        }
        let json = try #require(String(data: BrowserResponseMessage(requestId: nil, response: .rejected(reason: .appUnavailable, message: nil)).encoded(), encoding: .utf8))
        #expect(json.contains(#""reason":"app-unavailable""#))
        #expect(json.contains(#""type":"rejected""#))
    }

    @Test("makeNewDownloadRequest maps fields and never forwards sensitive headers")
    func newDownloadRequest() throws {
        let request = BrowserDownloadRequest(
            url: try #require(URL(string: "https://e.com/file")), referrer: URL(string: "https://e.com/"),
            fileName: "report", mimeType: "application/pdf",
            headers: [HTTPHeader(name: "User-Agent", value: "UA"), HTTPHeader(name: "Accept-Language", value: "en")],
            cookies: "a=b", browser: .chrome, explicit: true)
        let engine = request.makeNewDownloadRequest()
        #expect(engine.source == .browser)
        #expect(engine.fileName == "report.pdf")
        #expect(engine.userAgent == "UA")
        #expect(engine.headers == [HTTPHeader(name: "Accept-Language", value: "en")])
        #expect(engine.cookies == "a=b")
        #expect(engine.referrer?.absoluteString == "https://e.com/")
        var scheme = request
        scheme.origin = .urlScheme
        #expect(scheme.makeNewDownloadRequest().source == .urlScheme)
    }
}
