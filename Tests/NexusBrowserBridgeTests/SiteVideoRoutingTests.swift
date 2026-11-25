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
}
