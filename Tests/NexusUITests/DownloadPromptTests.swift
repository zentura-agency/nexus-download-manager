import Testing
import Foundation
import AppKit
import NexusCore
@testable import NexusUI

@Suite("IDM-style download pop-ups", .serialized)
@MainActor
struct DownloadPromptTests {
    @Test("Browser captures and page media open floating panels that close cleanly")
    func prompts() async throws {
        let env = try TestEnvironment.make()
        let model = await env.startedModel()
        let url = try #require(URL(string: "https://files.example.com/setup.dmg"))
        model.presentDownloadPrompt(url: url, referrer: nil, fileName: "setup.dmg",
                                    headers: [HTTPHeader(name: "User-Agent", value: "Test")], cookies: "a=b")
        #expect(model.promptPresenter.openCount == 1)
        let panel = try #require(NSApp.windows.compactMap { $0 as? NSPanel }.first { $0.title == "Download File Info" })
        #expect(panel.isFloatingPanel)
        #expect(panel.level == .floating)
        // Regression (B1): the pop-up must appear over full-screen browsers without switching Spaces.
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.canBecomeKey)

        let media = MediaCandidate(url: try #require(URL(string: "https://cdn.example/song.mp3")), kind: .directAudio)
        model.presentMediaPrompt(media)
        #expect(model.promptPresenter.openCount == 2)
        model.promptPresenter.closeAll()
        #expect(await eventually { model.promptPresenter.openCount == 0 })
    }

    @Test("The prefilled form carries browser headers and cookies into the engine request")
    func captureContext() throws {
        let env = try TestEnvironment.make()
        let model = AppModel(services: env.services)
        let prefill = AddDownloadPrefill(url: "https://files.example.com/a.zip", referrer: URL(string: "https://site.example/"),
                                         fileName: nil, headers: [HTTPHeader(name: "User-Agent", value: "BrowserUA/1")],
                                         cookies: "session=1", source: .browser, probeOnOpen: true, allowDuplicate: true)
        let vm = AddDownloadViewModel(model: model, prefill: prefill)
        let request = try vm.makeRequest(allowDuplicate: false)
        #expect(request.source == .browser)
        #expect(request.cookies == "session=1")
        #expect(request.userAgent == "BrowserUA/1")
        #expect(request.headers.contains { $0.name == "Referer" && $0.value == "https://site.example/" })
        #expect(vm.probeOnOpen)
    }
}
