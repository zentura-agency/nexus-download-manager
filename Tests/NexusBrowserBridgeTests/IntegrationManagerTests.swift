import Foundation
import NexusCore
import Testing
@testable import NexusBrowserBridge

@Suite("Browser integration manager", .serialized)
struct IntegrationManagerTests {
    struct Fixture {
        let manager: BrowserIntegrationManager
        let recorder: HandlerRecorder
        let repository: InMemoryBrowserRepository
        let settings: SettingsService
        let socketDir: URL
        let home: URL

        func cleanUp() async {
            await manager.stop()
            TestPaths.remove(socketDir)
            TestPaths.remove(home)
        }

        func client() -> IPCClient {
            IPCClient(configuration: IPCClient.Configuration(socketURL: manager.socketURL, responseTimeout: 5), launcher: nil)
        }
    }

    private func makeFixture(_ mutate: @Sendable (inout AppSettings) -> Void = { _ in },
                             states: [BrowserIntegrationState] = [], extensionsRoot: URL? = nil) async throws -> Fixture {
        let socketDir = try TestPaths.shortTempDirectory()
        let home = try TestPaths.tempDirectory()
        var initial = AppSettings()
        mutate(&initial)
        let settings = SettingsService(repository: InMemorySettingsRepository(initial), initial: initial)
        let repository = InMemoryBrowserRepository(states)
        let recorder = HandlerRecorder()
        let manager = BrowserIntegrationManager(
            repository: repository, settings: settings, paths: AppPaths(root: home.appendingPathComponent("data")),
            hostExecutableURL: URL(fileURLWithPath: "/Applications/Nexus.app/Contents/MacOS/nexus-native-host"),
            extensionsRootURL: extensionsRoot, appVersion: "9.8.7", homeDirectory: home,
            socketURL: socketDir.appendingPathComponent("s.sock"), handlers: recorder.handlers)
        return Fixture(manager: manager, recorder: recorder, repository: repository, settings: settings,
                       socketDir: socketDir, home: home)
    }

    @Test("Ping and getConfig over the real socket; lastSeen and version are recorded")
    func pingAndConfig() async throws {
        let f = try await makeFixture { $0.browser.excludedDomains = ["Example.org"]; $0.browser.minimumCaptureSize = 4096 }
        try await f.manager.start()
        #expect(await f.manager.isListening())
        let pong = try await f.client().send(BrowserWireRequest(type: "ping", requestId: "p1", browser: "chrome", extensionVersion: "2.0.1"))
        #expect(pong.response == .pong(appVersion: "9.8.7"))
        #expect(pong.requestId == "p1")
        let config = try await f.client().send(BrowserWireRequest(type: "getConfig", browser: "chrome"))
        guard case .config(let payload) = config.response else { Issue.record("expected config"); await f.cleanUp(); return }
        #expect(payload.enabled)
        #expect(payload.captureEnabled)
        #expect(payload.excludedDomains == ["example.org"])
        #expect(payload.minimumCaptureSize == 4096)
        let chrome = await f.repository.stored[.chrome]
        #expect(chrome?.extensionVersion == "2.0.1")
        #expect(chrome?.lastSeenAt != nil)
        await f.cleanUp()
        #expect(!(await f.manager.isListening()))
    }

    @Test("Accepted download reaches the handler with cookies; rejection reasons are reported")
    func downloads() async throws {
        let f = try await makeFixture { $0.browser.excludedDomains = ["blocked.test"] }
        try await f.manager.start()
        let accepted = try await f.client().send(.download("https://files.test/app.dmg", cookies: "sid=1"))
        guard case .accepted(let ids) = accepted.response else { Issue.record("expected accepted"); await f.cleanUp(); return }
        #expect(ids.count == 1)
        let recorded = await f.recorder.downloads
        #expect(recorded.count == 1)
        #expect(recorded.first?.cookies == "sid=1")
        #expect(recorded.first?.headerValue("user-agent") == "TestUA")
        #expect(recorded.first?.explicit == false)

        let excluded = try await f.client().send(.download("https://cdn.blocked.test/app.dmg"))
        #expect(excluded.response == .rejected(reason: .excluded, message: "domain is excluded"))

        let invalid = try await f.client().send(BrowserWireRequest(type: "download", requestId: "bad", browser: "chrome",
                                                                   url: "file:///etc/passwd"))
        guard case .rejected(let reason, _) = invalid.response else { Issue.record("expected rejection"); await f.cleanUp(); return }
        #expect(reason == .invalid)
        #expect(invalid.requestId == "bad")

        await f.recorder.setDownloadResult(.failure(.duplicate("already there")))
        let failed = try await f.client().send(.download("https://files.test/other.zip"))
        guard case .rejected(.error, _) = failed.response else { Issue.record("expected error rejection"); await f.cleanUp(); return }
        #expect(await f.recorder.downloads.count == 2)
        await f.cleanUp()
    }

    @Test("Capture off rejects automatic captures but allows explicit ones; disabled browser rejects both")
    func explicitVersusAutomatic() async throws {
        let f = try await makeFixture { $0.browser.captureEnabled = false; $0.browser.acceptCookies = false }
        try await f.manager.start()
        let automatic = try await f.client().send(.download("https://files.test/a.zip"))
        guard case .rejected(.disabled, _) = automatic.response else { Issue.record("expected disabled"); await f.cleanUp(); return }
        let explicit = try await f.client().send(.download("https://files.test/page", explicit: true, cookies: "a=b"))
        guard case .accepted = explicit.response else { Issue.record("expected accepted"); await f.cleanUp(); return }
        #expect(await f.recorder.downloads.first?.cookies == nil) // app does not accept cookies

        try await f.manager.setEnabled(.chrome, enabled: false)
        let disabled = try await f.client().send(.download("https://files.test/a.zip", explicit: true))
        guard case .rejected(.disabled, _) = disabled.response else { Issue.record("expected disabled"); await f.cleanUp(); return }
        let config = try await f.client().send(BrowserWireRequest(type: "getConfig", browser: "chrome"))
        guard case .config(let payload) = config.response else { Issue.record("expected config"); await f.cleanUp(); return }
        #expect(!payload.enabled)
        #expect(await f.repository.stored[.chrome]?.isEnabled == false)
        await f.cleanUp()
    }

    @Test("Batch and openApp reach their handlers")
    func batchAndOpen() async throws {
        let f = try await makeFixture()
        try await f.manager.start()
        let batch = try await f.client().send(BrowserWireRequest(type: "downloadBatch", browser: "firefox",
                                                                 urls: ["https://e.test/1.zip", "https://e.test/2.zip"]))
        guard case .accepted(let ids) = batch.response else { Issue.record("expected accepted"); await f.cleanUp(); return }
        #expect(ids.count == 2)
        #expect(await f.recorder.batches.first?.map(\.browser) == [.firefox, .firefox])
        let open = try await f.client().send(BrowserWireRequest(type: "openApp", browser: "firefox"))
        #expect(open.response == .accepted(downloadIDs: []))
        #expect(await f.recorder.openAppCount == 1)
        await f.cleanUp()
    }

    @Test("Detected media is de-duplicated, bounded to the most recent entries and broadcast")
    func media() async throws {
        let f = try await makeFixture()
        let events = f.manager.mediaEvents()
        var iterator = events.makeAsyncIterator()
        let first = BrowserWireRequest(type: "media", browser: "chrome", pageURL: "https://v.test/watch", pageTitle: "Video",
                                       candidates: [BrowserWireMediaCandidate(url: "https://v.test/a.m3u8"),
                                                    BrowserWireMediaCandidate(url: "https://v.test/b.mp4", mime: "video/mp4")])
        let response = await f.manager.handle(message: try first.encoded())
        #expect(try BrowserResponseMessage.decode(response).response == .accepted(downloadIDs: []))
        #expect(await iterator.next()?.count == 2)
        #expect(await f.manager.detectedMedia().map(\.kind) == [.hls, .directVideo])

        for i in 0..<210 {
            let r = BrowserWireRequest(type: "media", browser: "chrome",
                                       candidates: [BrowserWireMediaCandidate(url: "https://v.test/\(i).mp4")])
            _ = await f.manager.handle(message: try r.encoded())
        }
        let items = await f.manager.detectedMedia()
        #expect(items.count == 200)
        #expect(items.first?.url.absoluteString == "https://v.test/209.mp4")
        #expect(!items.contains { $0.url.absoluteString == "https://v.test/a.m3u8" })

        // Re-reporting moves an entry to the front without duplicating it.
        let again = BrowserWireRequest(type: "media", browser: "chrome", candidates: [BrowserWireMediaCandidate(url: "https://v.test/50.mp4")])
        _ = await f.manager.handle(message: try again.encoded())
        let reordered = await f.manager.detectedMedia()
        #expect(reordered.first?.url.absoluteString == "https://v.test/50.mp4")
        #expect(reordered.filter { $0.url.absoluteString == "https://v.test/50.mp4" }.count == 1)

        await f.manager.clearDetectedMedia()
        #expect(await f.manager.detectedMedia().isEmpty)
        await f.cleanUp()
    }

    @Test("Media reports are refused when detection is off")
    func mediaDisabled() async throws {
        let f = try await makeFixture { $0.browser.detectMedia = false }
        let r = BrowserWireRequest(type: "media", browser: "chrome", candidates: [BrowserWireMediaCandidate(url: "https://v.test/a.mp4")])
        let response = try BrowserResponseMessage.decode(await f.manager.handle(message: try r.encoded()))
        guard case .rejected(.disabled, _) = response.response else { Issue.record("expected disabled"); await f.cleanUp(); return }
        #expect(await f.manager.detectedMedia().isEmpty)
        await f.cleanUp()
    }

    @Test("URL scheme requests are explicit, honor the browser switch and never carry cookies")
    func urlScheme() async throws {
        let f = try await makeFixture { $0.browser.captureEnabled = false }
        let link = try #require(URL(string: "nexusdm://add?url=https%3A%2F%2Fe.test%2Fa.iso&cookies=x%3Dy&browser=safari"))
        let result = await f.manager.handle(urlSchemeRequest: link)
        #expect((try? result.get())?.count == 1)
        let recorded = await f.recorder.downloads
        #expect(recorded.first?.origin == .urlScheme)
        #expect(recorded.first?.explicit == true)
        #expect(recorded.first?.cookies == nil)

        let open = await f.manager.handle(urlSchemeRequest: NexusURLSchemeCodec.openURL)
        #expect((try? open.get()) == [])
        #expect(await f.recorder.openAppCount == 1)

        let bad = await f.manager.handle(urlSchemeRequest: try #require(URL(string: "nexusdm://format?disk=1")))
        #expect((try? bad.get()) == nil)

        try await f.manager.setEnabled(.safari, enabled: false)
        let disabled = await f.manager.handle(urlSchemeRequest: link)
        #expect((try? disabled.get()) == nil)
        #expect(await f.recorder.downloads.count == 1)
        await f.cleanUp()
    }

    @Test("Host install/uninstall updates the persisted state; Safari is unsupported")
    func installState() async throws {
        let f = try await makeFixture()
        try await f.manager.installHost(for: .firefox)
        var states = await f.manager.states()
        #expect(states.map(\.browser) == [.chrome, .firefox, .safari])
        #expect(states.first { $0.browser == .firefox }?.isHostInstalled == true)
        #expect(states.first { $0.browser == .chrome }?.isHostInstalled == false)
        try await f.manager.uninstallHost(for: .firefox)
        states = await f.manager.states()
        #expect(states.first { $0.browser == .firefox }?.isHostInstalled == false)
        await #expect(throws: NexusError.self) { try await f.manager.installHost(for: .safari) }
        await f.cleanUp()
    }

    @Test("Extension directories resolve only when present")
    func extensionDirectories() async throws {
        let root = try TestPaths.tempDirectory()
        defer { TestPaths.remove(root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("chrome"), withIntermediateDirectories: true)
        let f = try await makeFixture(extensionsRoot: root)
        #expect(f.manager.extensionDirectory(for: .chrome)?.lastPathComponent == "chrome")
        #expect(f.manager.extensionDirectory(for: .firefox) == nil)
        await f.cleanUp()
    }

    @Test("Malformed bytes produce an invalid rejection instead of failing")
    func malformed() async throws {
        let f = try await makeFixture()
        let response = try BrowserResponseMessage.decode(await f.manager.handle(message: Data([0xff, 0x00, 0x7b])))
        guard case .rejected(.invalid, _) = response.response else { Issue.record("expected invalid"); await f.cleanUp(); return }
        await f.cleanUp()
    }
}
