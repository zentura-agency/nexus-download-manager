import Foundation
import Testing
import NexusCore
@testable import NexusBrowserBridge

@Suite("Site video pages from the browser")
struct SiteVideoRoutingTests {
    private func request(_ url: String, explicit: Bool = true, origin: BrowserRequestOrigin = .nativeMessaging,
                         incognito: Bool = false) -> BrowserDownloadRequest {
        var r = BrowserDownloadRequest(url: URL(string: url) ?? URL(fileURLWithPath: "/"),
                                       pageURL: URL(string: url), browser: .chrome, explicit: explicit, origin: origin)
        r.cookies = "SID=secret"
        r.headers = [HTTPHeader(name: "User-Agent", value: "Mozilla/5.0 Test")]
        r.incognito = incognito
        r.pageTitle = "(2) Me at the zoo - YouTube"
        return r
    }

    @Test("A video page sent on purpose opens the quality picker with the canonical URL and the session")
    func explicitSitePage() {
        let d = BrowserRequestRouting.decide(request("https://www.youtube.com/watch?v=jNQXAC9IVRw&t=5s"), mediaKind: nil,
                                             showDownloadPrompt: true, uiAvailable: true)
        guard case .mediaPrompt(let c) = d else { Issue.record("expected the picker, got \(d)"); return }
        #expect(c.kind == .sitePage)
        #expect(c.url.absoluteString.contains("jNQXAC9IVRw"))
        #expect(!c.url.absoluteString.contains("t=5s"), "canonical URL")
        #expect(c.cookieHeader == "SID=secret")
        #expect(c.userAgent == "Mozilla/5.0 Test")
    }

    @Test("Private windows and nexusdm:// requests carry no session")
    func noSessionWhenNotAllowed() {
        for r in [request("https://x.com/a/status/1600649710662213632", incognito: true),
                  request("https://x.com/a/status/1600649710662213632", origin: .urlScheme)] {
            guard case .mediaPrompt(let c) = BrowserRequestRouting.decide(r, mediaKind: nil, showDownloadPrompt: true, uiAvailable: true) else {
                Issue.record("expected the picker"); continue
            }
            #expect(c.cookieHeader == nil)
            #expect(c.userAgent == nil)
        }
    }

    @Test("Passive captures, non-site pages and lookalike hosts keep the old behaviour")
    func otherRequestsUnchanged() {
        #expect(BrowserRequestRouting.decide(request("https://www.youtube.com/watch?v=x", explicit: false), mediaKind: nil,
                                             showDownloadPrompt: true, uiAvailable: true) == .downloadPrompt)
        #expect(BrowserRequestRouting.decide(request("https://youtube.com.evil.example/watch?v=x"), mediaKind: nil,
                                             showDownloadPrompt: true, uiAvailable: true) == .downloadPrompt)
        #expect(BrowserRequestRouting.decide(request("https://cdn.example/file.zip"), mediaKind: nil,
                                             showDownloadPrompt: false, uiAvailable: true) == .addImmediately)
        #expect(BrowserRequestRouting.decide(request("https://www.youtube.com/watch?v=x"), mediaKind: nil,
                                             showDownloadPrompt: true, uiAvailable: false) == .addImmediately)
    }

    @Test("The session is never encoded with a media candidate")
    func sessionIsRuntimeOnly() throws {
        let c = MediaCandidate(url: URL(string: "https://www.youtube.com/watch?v=x")!, kind: .sitePage,
                               cookieHeader: "SID=secret", userAgent: "UA")
        let json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(!json.contains("secret"))
        #expect(!json.contains("UA\""))
        let back = try JSONDecoder().decode(MediaCandidate.self, from: Data(json.utf8))
        #expect(back.cookieHeader == nil && back.kind == .sitePage)
    }
    @Test("Any other site's page goes to the site engine only when the user asked for it, and never with the session")
    func siteEnginePages() {
        var asked = request("https://www.ted.com/talks/some_talk#t=3")
        asked.siteEngine = true
        let d = BrowserRequestRouting.decide(asked, mediaKind: nil, showDownloadPrompt: true, uiAvailable: true)
        guard case .mediaPrompt(let c) = d else { Issue.record("expected the picker, got \(d)"); return }
        #expect(c.kind == .sitePage)
        #expect(c.url.absoluteString == "https://www.ted.com/talks/some_talk")
        #expect(c.cookieHeader == nil && c.userAgent == nil, "no browser session for other sites")
        // Without the flag (or not explicit), a page is an ordinary download request.
        let plain = BrowserRequestRouting.decide(request("https://www.ted.com/talks/some_talk"), mediaKind: nil,
                                                 showDownloadPrompt: true, uiAvailable: true)
        #expect(plain == .downloadPrompt)
        var automatic = request("https://www.ted.com/talks/some_talk", explicit: false)
        automatic.siteEngine = true
        #expect(BrowserRequestRouting.decide(automatic, mediaKind: nil, showDownloadPrompt: true, uiAvailable: true) == .downloadPrompt)
    }

    @Test("A playlist or channel page sent on purpose opens the chooser, without the session")
    func playlistPages() {
        let d = BrowserRequestRouting.decide(request("https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf&si=x"),
                                             mediaKind: nil, showDownloadPrompt: true, uiAvailable: true)
        guard case .mediaPrompt(let c) = d else { Issue.record("expected the chooser, got \(d)"); return }
        #expect(c.url.absoluteString == "https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")
        #expect(c.cookieHeader == nil)
    }

    @Test("The validator keeps the site engine flag only for explicit requests")
    func validatorFlag() throws {
        func wire(_ explicit: Bool) throws -> BrowserDownloadRequest {
            let json = #"{"v":1,"type":"download","requestId":"r1","browser":"chrome","url":"https://www.ted.com/talks/x","explicit":\#(explicit),"siteEngine":true}"#
            guard case .download(let r) = try BrowserMessageValidator.decode(Data(json.utf8)).request else { throw NexusError.invalidArgument("not a download") }
            return r
        }
        #expect(try wire(true).siteEngine == true)
        #expect(try wire(false).siteEngine == nil)
    }
}
