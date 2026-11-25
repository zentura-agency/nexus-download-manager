import Foundation
import Testing
import NexusCore
@testable import NexusSiteMedia

@Suite("Security review fixes (proxy, leftover cookies)")
struct SecurityReviewFixTests {
    private func proxy(_ kind: ProxyKind, host: String = "proxy.lan", port: Int = 8080, user: String = "", password: Bool = false) -> ProxySettings {
        var p = ProxySettings()
        p.kind = kind; p.host = host; p.port = port; p.username = user; p.hasPassword = password
        return p
    }

    @Test("Nexus's proxy reaches yt-dlp; 'none' forces direct; a password-protected proxy refuses instead of bypassing")
    func proxyMapping() throws {
        #expect(SiteRunOptions.proxy(from: proxy(.system)) == (nil, nil))
        #expect(SiteRunOptions.proxy(from: proxy(.none)).url == "")
        #expect(SiteRunOptions.proxy(from: proxy(.http)).url == "http://proxy.lan:8080")
        #expect(SiteRunOptions.proxy(from: proxy(.socks5, port: 1080)).url == "socks5://proxy.lan:1080")
        #expect(SiteRunOptions.proxy(from: proxy(.https, user: "me")).url == "https://me@proxy.lan:8080")
        let locked = SiteRunOptions.proxy(from: proxy(.http, user: "me", password: true))
        #expect(locked.url == nil && locked.refusal != nil)
        #expect(SiteRunOptions.proxy(from: proxy(.http, host: "", port: 0)).refusal != nil)
    }

    @Test("The builder passes --proxy, uses an empty value for direct, and refuses when the proxy can't be used")
    func builderProxy() throws {
        let toolchain = SiteToolchain(ytDlp: URL(fileURLWithPath: "/tmp/yt-dlp"), ytDlpVersion: "1",
                                      runtimeDirectory: URL(fileURLWithPath: "/tmp/rt"))
        let direct = try YtDlpArgumentBuilder.hardenedPrefix(toolchain: toolchain, cookieFile: nil, userAgent: nil,
                                                             options: SiteRunOptions(proxyURL: ""))
        let i = try #require(direct.firstIndex(of: "--proxy"))
        #expect(direct[i + 1] == "")
        let via = try YtDlpArgumentBuilder.hardenedPrefix(toolchain: toolchain, cookieFile: nil, userAgent: nil,
                                                          options: SiteRunOptions(proxyURL: "socks5://proxy.lan:1080"))
        #expect(via.contains("socks5://proxy.lan:1080"))
        #expect(throws: NexusError.self) {
            _ = try YtDlpArgumentBuilder.hardenedPrefix(toolchain: toolchain, cookieFile: nil, userAgent: nil,
                                                        options: SiteRunOptions(proxyRefusal: "needs a password"))
        }
    }

    @Test("Launch removes cookie files and page-reading folders left by an interrupted run, and nothing else")
    func sweepLeftovers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nxsweep-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let resolve = root.appendingPathComponent("resolve-abc/c", isDirectory: true)
        let mediaCookies = root.appendingPathComponent("media-123/c", isDirectory: true)
        let mediaPart = root.appendingPathComponent("media-123/tmp", isDirectory: true)
        let other = root.appendingPathComponent("keep-me", isDirectory: true)
        for dir in [resolve, mediaCookies, mediaPart, other] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        try Data("SID\tsecret".utf8).write(to: resolve.appendingPathComponent("cookies.txt"))
        try Data("SID\tsecret".utf8).write(to: mediaCookies.appendingPathComponent("cookies.txt"))
        try Data("partial".utf8).write(to: mediaPart.appendingPathComponent("video.part"))
        #expect(SiteMediaCleanup.sweep(temporaryRoot: root) == 2)
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("resolve-abc").path))
        #expect(!fm.fileExists(atPath: mediaCookies.path))
        #expect(fm.fileExists(atPath: mediaPart.appendingPathComponent("video.part").path), "paused downloads keep their parts")
        #expect(fm.fileExists(atPath: other.path))
        #expect((try root.resourceValues(forKeys: [.isExcludedFromBackupKey])).isExcludedFromBackup == true)
    }
}

@Suite("Tool downloads: GitHub rate limit (found in live testing)")
struct ToolRateLimitTests {
    @Test func plainMessageWithTheTimeToRetry() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let msg = URLSessionToolFetcher.rateLimitMessage(status: 403, remaining: "0", reset: "1001800", retryAfter: nil, now: now)
        #expect(msg?.contains("limiting requests from this network") == true)
        #expect(msg?.contains("Try again after") == true)
        #expect(URLSessionToolFetcher.rateLimitMessage(status: 429, remaining: nil, reset: nil, retryAfter: "60", now: now) != nil)
        #expect(URLSessionToolFetcher.rateLimitMessage(status: 403, remaining: "57", reset: "1001800", retryAfter: nil, now: now) == nil,
                "a 403 that isn't the rate limit stays an ordinary error")
        #expect(URLSessionToolFetcher.rateLimitMessage(status: 404, remaining: "0", reset: nil, retryAfter: nil, now: now) == nil)
    }
}
