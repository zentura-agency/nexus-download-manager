import Testing
import Foundation
import os
import NexusCore
@testable import NexusBrowserBridge

/// Records launch requests instead of opening browsers.
final class FakeBrowserLauncher: BrowserLaunching {
    let installed: [String: URL]
    private let log = OSAllocatedUnfairLock<[String]>(initialState: [])
    init(installed: [String]) {
        self.installed = Dictionary(uniqueKeysWithValues: installed.map { ($0, URL(fileURLWithPath: "/Applications/\($0).app")) })
    }
    var calls: [String] { log.withLock { $0 } }
    func applicationURL(bundleID: String) -> URL? { installed[bundleID] }
    func open(pageURL: URL, inBrowserAt appURL: URL) async throws {
        log.withLock { $0.append("open \(pageURL.absoluteString) in \(appURL.lastPathComponent)") }
    }
    func showSafariExtensionSettings(extensionBundleID: String) async throws {
        log.withLock { $0.append("safari \(extensionBundleID)") }
    }
}

@Suite("Browser catalog and auto-integration", .serialized)
struct AutoIntegrationTests {
    private func makeHome() throws -> URL {
        let home = URL(fileURLWithPath: "/tmp/nxai-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Application Support"),
                                                withIntermediateDirectories: true)
        return home
    }

    /// A real executable file standing in for the bundled native host.
    private func makeHost(in home: URL) throws -> URL {
        let host = home.appendingPathComponent("nexus-native-host")
        try Data("#!/bin/sh\n".utf8).write(to: host)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: host.path)
        return host
    }

    private func manager(home: URL, host: URL, launcher: FakeBrowserLauncher, auto: Bool = true) async throws -> BrowserIntegrationManager {
        var s = AppSettings()
        s.browser.autoIntegrateBrowsers = auto
        let settings = SettingsService(repository: InMemorySettingsRepository(s), initial: s)
        _ = try await settings.load()
        return BrowserIntegrationManager(
            repository: InMemoryBrowserRepository(), settings: settings, paths: AppPaths(root: home.appendingPathComponent("data")),
            hostExecutableURL: host, extensionsRootURL: nil, appVersion: "1.0", homeDirectory: home,
            socketURL: URL(fileURLWithPath: "/tmp/nxai-\(UUID().uuidString.prefix(6)).sock"), launcher: launcher,
            handlers: BrowserIntegrationHandlers(onDownload: { _ in .success(UUID()) }, onBatch: { _ in .success([]) }, onOpenApp: {}))
    }

    @Test("Catalog covers every supported browser family with unique bundle ids")
    func catalog() {
        let ids = BrowserCatalog.entries.map(\.bundleID)
        #expect(Set(ids).count == ids.count)
        for id in ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi",
                   "com.operasoftware.Opera", "company.thebrowser.Browser", "org.chromium.Chromium",
                   "org.mozilla.firefox", "com.apple.Safari", "ru.yandex.desktop.yandex-browser",
                   "com.operasoftware.OperaGX", "com.brave.Browser.beta"] {
            #expect(BrowserCatalog.entry(bundleID: id) != nil, "\(id) missing")
        }
        #expect(BrowserCatalog.entries(in: .chromium).allSatisfy { $0.extensionsPageURL?.hasSuffix("://extensions") == true })
    }

    @Test("Auto-integration writes manifests for installed browsers only")
    func autoIntegration() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let host = try makeHost(in: home)
        let launcher = FakeBrowserLauncher(installed: ["com.google.Chrome", "com.brave.Browser", "company.thebrowser.Browser", "org.mozilla.firefox"])
        let m = try await manager(home: home, host: host, launcher: launcher)
        let written = await m.autoIntegrateIfEnabled()
        let paths = Set(written.map(\.path))
        let support = home.appendingPathComponent("Library/Application Support").path
        let name = "com.nexusdm.native_host.json"
        #expect(paths.contains("\(support)/Google/Chrome/NativeMessagingHosts/\(name)"))
        #expect(paths.contains("\(support)/BraveSoftware/Brave-Browser/NativeMessagingHosts/\(name)"))
        #expect(paths.contains("\(support)/Arc/User Data/NativeMessagingHosts/\(name)"))
        #expect(paths.contains("\(support)/Mozilla/NativeMessagingHosts/\(name)"))
        #expect(!paths.contains { $0.contains("Microsoft Edge") || $0.contains("Vivaldi") }, "not installed → no manifest")
        let detected = await m.detectedBrowsers()
        #expect(detected.first { $0.id == "com.brave.Browser" }?.isHostInstalled == true)
        #expect(detected.contains { $0.id == "com.google.Chrome" && $0.family == .chromium })
        #expect(!detected.contains { $0.id == "com.vivaldi.Vivaldi" })
        // Manifest points at the host and allows only our extension.
        let data = try Data(contentsOf: URL(fileURLWithPath: "\(support)/Arc/User Data/NativeMessagingHosts/\(name)"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["path"] as? String == host.standardizedFileURL.path)
        #expect(json["allowed_origins"] as? [String] == [ChromeExtensionIdentity.origin])
    }

    @Test("Auto-integration respects the setting and a missing host executable")
    func autoIntegrationSkipped() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let launcher = FakeBrowserLauncher(installed: ["com.google.Chrome"])
        let off = try await manager(home: home, host: try makeHost(in: home), launcher: launcher, auto: false)
        #expect(await off.autoIntegrateIfEnabled().isEmpty)
        let noHost = try await manager(home: home, host: home.appendingPathComponent("missing-host"), launcher: launcher)
        #expect(await noHost.autoIntegrateIfEnabled().isEmpty)
    }

    @Test("Unlisted Chromium browsers are discovered by profile layout; Electron apps are not")
    func discovery() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support")
        let fm = FileManager.default
        // Chromium-style user data: Local State + Default/Preferences.
        for rel in ["Thorium", "UCWeb/UCBrowser/User Data"] {
            let dir = support.appendingPathComponent(rel)
            try fm.createDirectory(at: dir.appendingPathComponent("Default"), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: dir.appendingPathComponent("Local State"))
            try Data("{}".utf8).write(to: dir.appendingPathComponent("Default/Preferences"))
        }
        // Electron app: Local State and Preferences at the root, no Default profile.
        let slack = support.appendingPathComponent("Slack")
        try fm.createDirectory(at: slack, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: slack.appendingPathComponent("Local State"))
        try Data("{}".utf8).write(to: slack.appendingPathComponent("Preferences"))

        let m = try await manager(home: home, host: try makeHost(in: home), launcher: FakeBrowserLauncher(installed: []))
        // Automatic integration never writes into unlisted apps' folders.
        let written = Set(await m.autoIntegrateIfEnabled().map(\.path))
        #expect(!written.contains { $0.contains("/Thorium/") || $0.contains("/UCWeb/") || $0.contains("/Slack/") })
        let detected = await m.detectedBrowsers()
        let thorium = try #require(detected.first { $0.id == ChromiumProfileScanner.identifier(for: "Thorium") })
        #expect(!thorium.isHostInstalled)
        #expect(thorium.name == "Thorium (Chromium-based)")
        #expect(detected.contains { $0.name == "UCWeb (Chromium-based)" })
        #expect(!detected.contains { $0.name.hasPrefix("Slack") })
        // Set Up for a discovered browser rewrites its manifest; traversal ids are refused.
        try await m.setUpBrowser(id: thorium.id)
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("Thorium/NativeMessagingHosts/com.nexusdm.native_host.json").path))
        #expect(await m.detectedBrowsers().first { $0.id == thorium.id }?.isHostInstalled == true)
        await #expect(throws: NexusError.self) {
            try await m.setUpBrowser(id: ChromiumProfileScanner.identifier(for: "../../etc"))
        }
    }

    @Test("Set Up registers the host and opens the browser's extensions page")
    func setUp() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let launcher = FakeBrowserLauncher(installed: ["com.microsoft.edgemac", "com.apple.Safari"])
        let m = try await manager(home: home, host: try makeHost(in: home), launcher: launcher, auto: false)
        try await m.setUpBrowser(id: "com.microsoft.edgemac")
        try await m.setUpBrowser(id: "com.apple.Safari")
        #expect(launcher.calls == ["open edge://extensions in com.microsoft.edgemac.app",
                                   "safari \(BrowserIntegrationManager.safariExtensionBundleID)"])
        #expect(await m.detectedBrowsers().first { $0.id == "com.microsoft.edgemac" }?.isHostInstalled == true)
        await #expect(throws: NexusError.self) { try await m.setUpBrowser(id: "com.vivaldi.Vivaldi") }
        await #expect(throws: NexusError.self) { try await m.setUpBrowser(id: "unknown.browser") }
    }
}

@Suite("Browser request routing")
struct BrowserRequestRoutingTests {
    private func request(_ url: String, explicit: Bool = false, origin: BrowserRequestOrigin = .nativeMessaging) -> BrowserDownloadRequest {
        BrowserDownloadRequest(url: URL(string: url) ?? URL(fileURLWithPath: "/"), pageURL: URL(string: "https://site.example/watch"),
                               browser: .chrome, explicit: explicit, origin: origin)
    }

    @Test("Streams open the media pop-up")
    func streams() {
        let d = BrowserRequestRouting.decide(request("https://cdn.example/master.m3u8"), mediaKind: .hls,
                                             showDownloadPrompt: false, uiAvailable: true)
        guard case .mediaPrompt(let c) = d else { Issue.record("expected media prompt, got \(d)"); return }
        #expect(c.kind == .hls)
        #expect(c.pageURL?.host == "site.example")
    }

    @Test("B17: the page title reaches the media pop-up, cleaned of counters and the site name")
    func pageTitleReachesMediaPrompt() {
        var r = request("https://hls-cdn.example/0/hls.m3u8")
        r.pageURL = URL(string: "https://www.videosite.example/watch/42")
        r.pageTitle = "(3) Big Buck Bunny 4K - Videosite"
        let d = BrowserRequestRouting.decide(r, mediaKind: .hls, showDownloadPrompt: false, uiAvailable: true)
        guard case .mediaPrompt(let c) = d else { Issue.record("expected media prompt, got \(d)"); return }
        #expect(c.pageTitle == "Big Buck Bunny 4K")
    }

    @Test("B17: download messages keep pageTitle through validation")
    func validatorKeepsPageTitle() throws {
        let wire = BrowserWireRequest(type: "download", browser: "chrome", url: "https://cdn.example/hls.m3u8",
                                      pageURL: "https://site.example/v", pageTitle: "My Talk")
        guard case .download(let req) = try BrowserMessageValidator.validate(wire).request else {
            Issue.record("expected a download message"); return
        }
        #expect(req.pageTitle == "My Talk")
    }

    @Test("Media picked from the page overlay opens the media pop-up; captured files use the download pop-up")
    func pickedVersusCaptured() {
        #expect({ if case .mediaPrompt = BrowserRequestRouting.decide(request("https://cdn.example/a.mp4", explicit: true), mediaKind: .directVideo, showDownloadPrompt: true, uiAvailable: true) { return true }; return false }())
        #expect(BrowserRequestRouting.decide(request("https://cdn.example/a.mp4"), mediaKind: .directVideo,
                                             showDownloadPrompt: true, uiAvailable: true) == .downloadPrompt)
        #expect(BrowserRequestRouting.decide(request("https://x.example/f.zip"), mediaKind: nil,
                                             showDownloadPrompt: true, uiAvailable: true) == .downloadPrompt)
        #expect(BrowserRequestRouting.decide(request("https://x.example/f.zip"), mediaKind: nil,
                                             showDownloadPrompt: false, uiAvailable: true) == .addImmediately)
    }

    @Test("URL-scheme requests always need confirmation")
    func urlScheme() {
        let r = request("https://x.example/f.zip", explicit: true, origin: .urlScheme)
        #expect(BrowserRequestRouting.decide(r, mediaKind: nil, showDownloadPrompt: false, uiAvailable: true) == .downloadPrompt)
        if case .reject = BrowserRequestRouting.decide(r, mediaKind: nil, showDownloadPrompt: false, uiAvailable: false) {} else {
            Issue.record("headless URL-scheme request must be rejected")
        }
    }

    @Test("Headless mode adds directly")
    func headless() {
        #expect(BrowserRequestRouting.decide(request("https://cdn.example/m.mpd"), mediaKind: .dash,
                                             showDownloadPrompt: true, uiAvailable: false) == .addImmediately)
    }
}
