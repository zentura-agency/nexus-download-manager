import Foundation
import NexusCore
import Testing
@testable import NexusBrowserBridge

@Suite("Capture policy")
struct CapturePolicyTests {
    private func request(_ url: String, explicit: Bool = false, size: Int64? = 10_000_000, fileName: String? = nil,
                         incognito: Bool = false, page: String? = nil, cookies: String? = nil) -> BrowserDownloadRequest {
        BrowserDownloadRequest(url: URL(string: url) ?? URL(fileURLWithPath: "/"), pageURL: page.flatMap(URL.init(string:)),
                               fileName: fileName, fileSize: size, cookies: cookies, browser: .chrome,
                               incognito: incognito, explicit: explicit)
    }

    private var settings: BrowserSettings {
        var s = BrowserSettings()
        s.capturedExtensions = ["zip", "dmg", "pdf"]
        s.excludedDomains = ["example.org"]
        s.excludedExtensions = ["exe"]
        s.minimumCaptureSize = 1_000_000
        return s
    }

    private func reason(_ d: CaptureDecision) -> BrowserRejectionReason? {
        if case .reject(let r, _) = d { return r }
        return nil
    }

    @Test("Eligible automatic capture is accepted")
    func accepted() {
        guard case .accept(let r) = CapturePolicy.evaluate(request("https://files.test/a.zip"), settings: settings, browserEnabled: true) else {
            Issue.record("expected accept")
            return
        }
        #expect(r.url.absoluteString == "https://files.test/a.zip")
    }

    @Test("Excluded domain applies to the domain and its subdomains, and to the page host")
    func excludedDomain() {
        for url in ["https://example.org/a.zip", "https://dl.example.org/a.zip", "https://a.b.example.org/a.zip"] {
            #expect(reason(CapturePolicy.evaluate(request(url), settings: settings, browserEnabled: true)) == .excluded)
        }
        #expect(reason(CapturePolicy.evaluate(request("https://notexample.org/a.zip"), settings: settings, browserEnabled: true)) == nil)
        let cdn = request("https://cdn.other.test/a.zip", page: "https://www.example.org/downloads")
        #expect(reason(CapturePolicy.evaluate(cdn, settings: settings, browserEnabled: true)) == .excluded)
    }

    @Test("Extension filters: excluded list, captured list, file name preferred over URL")
    func extensions() {
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/setup.exe"), settings: settings, browserEnabled: true)) == .excluded)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/page.html"), settings: settings, browserEnabled: true)) == .excluded)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/get?id=1"), settings: settings, browserEnabled: true)) == .excluded)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/get?id=1", fileName: "Manual.PDF"), settings: settings, browserEnabled: true)) == nil)
        var any = settings
        any.capturedExtensions = []
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/get?id=1"), settings: any, browserEnabled: true)) == nil)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/x.exe"), settings: any, browserEnabled: true)) == .excluded)
    }

    @Test("Minimum capture size applies to known sizes only")
    func minimumSize() {
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip", size: 999_999), settings: settings, browserEnabled: true)) == .excluded)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip", size: 1_000_000), settings: settings, browserEnabled: true)) == nil)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip", size: nil), settings: settings, browserEnabled: true)) == nil)
    }

    @Test("Disabled browser rejects even explicit requests")
    func disabledBrowser() {
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip"), settings: settings, browserEnabled: false)) == .disabled)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip", explicit: true), settings: settings, browserEnabled: false)) == .disabled)
    }

    @Test("Explicit requests bypass capture toggle and filters; automatic ones do not")
    func explicitVersusAutomatic() {
        var off = settings
        off.captureEnabled = false
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip"), settings: off, browserEnabled: true)) == .disabled)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip", explicit: true), settings: off, browserEnabled: true)) == nil)
        let filtered = request("https://dl.example.org/tool.exe", explicit: true, size: 10)
        #expect(reason(CapturePolicy.evaluate(filtered, settings: settings, browserEnabled: true)) == nil)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip", incognito: true), settings: settings, browserEnabled: true)) == .disabled)
        #expect(reason(CapturePolicy.evaluate(request("https://f.test/a.zip", explicit: true, incognito: true), settings: settings, browserEnabled: true)) == nil)
    }

    @Test("Cookies are dropped unless the app accepts them")
    func cookies() {
        var noCookies = settings
        noCookies.acceptCookies = false
        if case .accept(let r) = CapturePolicy.evaluate(request("https://f.test/a.zip", cookies: "a=b"), settings: noCookies, browserEnabled: true) {
            #expect(r.cookies == nil)
        } else {
            Issue.record("expected accept")
        }
        if case .accept(let r) = CapturePolicy.evaluate(request("https://f.test/a.zip", cookies: "a=b"), settings: settings, browserEnabled: true) {
            #expect(r.cookies == "a=b")
        } else {
            Issue.record("expected accept")
        }
    }
}
