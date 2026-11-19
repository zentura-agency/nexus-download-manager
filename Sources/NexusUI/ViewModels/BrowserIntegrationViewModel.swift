import Foundation
import Observation
import NexusCore

/// Browser Integration screen: per-browser host/extension state, IPC status and detected media.
@MainActor @Observable
final class BrowserIntegrationViewModel {
    let model: AppModel
    private(set) var states: [BrowserKind: BrowserIntegrationState] = [:]
    private(set) var isListening: Bool?
    private(set) var busy: Set<BrowserKind> = []
    private(set) var isLoaded = false
    /// Every supported browser found on this Mac.
    private(set) var detected: [DetectedBrowser] = []
    private(set) var settingUp: Set<String> = []

    init(model: AppModel) {
        self.model = model
    }

    var media: [MediaCandidate] { model.detectedMedia }

    func state(for browser: BrowserKind) -> BrowserIntegrationState {
        states[browser] ?? BrowserIntegrationState(browser: browser, isEnabled: false)
    }

    /// Safari talks to the app through its app extension, so no native host manifest is installed.
    nonisolated static func usesNativeHost(_ browser: BrowserKind) -> Bool { browser != .safari }

    func refresh() async {
        let list = await model.services.browser.states()
        states = Dictionary(list.map { ($0.browser, $0) }, uniquingKeysWith: { a, _ in a })
        isListening = await model.services.browser.isListening()
        detected = await model.services.browser.detectedBrowsers()
        isLoaded = true
    }

    func setEnabled(_ browser: BrowserKind, enabled: Bool) async {
        await run(browser, context: enabled ? "Enable \(browser.displayName)" : "Disable \(browser.displayName)") {
            try await self.model.services.browser.setEnabled(browser, enabled: enabled)
        }
    }

    func installHost(_ browser: BrowserKind) async {
        await run(browser, context: "Install native host for \(browser.displayName)") {
            try await self.model.services.browser.installHost(for: browser)
        }
    }

    func uninstallHost(_ browser: BrowserKind) async {
        await run(browser, context: "Uninstall native host for \(browser.displayName)") {
            try await self.model.services.browser.uninstallHost(for: browser)
        }
    }

    /// One-click setup: registers the native host, reveals the bundled extension folder in Finder
    /// and opens the browser's extensions page (Safari: its extension settings).
    func setUp(_ browser: DetectedBrowser) async {
        settingUp.insert(browser.id)
        if browser.family != .safari { revealExtension(browser.family.integrationKind) }
        await model.perform("Set up \(browser.name)") {
            try await self.model.services.browser.setUpBrowser(id: browser.id)
        }
        settingUp.remove(browser.id)
        await refresh()
    }

    /// Short instruction shown next to a detected browser.
    nonisolated static func setupHint(for browser: DetectedBrowser) -> String {
        switch browser.family {
        case .chromium where browser.id.hasPrefix("chromium-dir:"):
            return "Found by its Chromium profile folder. Set Up connects it to Nexus and shows the extension folder; then open its extensions page, turn on Developer mode, click Load unpacked and choose the “chrome” folder."
        case .chromium:
            return "Set Up opens \(browser.extensionsPageURL ?? "the extensions page") and the extension folder. Turn on Developer mode, click Load unpacked, and choose the “chrome” folder."
        case .firefox:
            return "Set Up opens about:debugging and the extension folder. Click Load Temporary Add-on… and choose manifest.json in the “firefox” folder."
        case .safari:
            return "Set Up opens Safari's extension settings. Turn on Nexus Download Manager (unsigned builds also need Develop → Allow Unsigned Extensions)."
        }
    }

    func extensionDirectory(_ browser: BrowserKind) -> URL? {
        model.services.browser.extensionDirectory(for: browser)
    }

    func revealExtension(_ browser: BrowserKind) {
        guard let url = extensionDirectory(browser) else {
            model.coordinator.report(NexusError.notFound("Bundled extension for \(browser.displayName)"), context: "Reveal extension")
            return
        }
        SystemActions.reveal(url)
    }

    func clearMedia() async {
        await model.services.browser.clearDetectedMedia()
        model.detectedMedia = await model.services.browser.detectedMedia()
    }

    private func run(_ browser: BrowserKind, context: String, _ op: () async throws -> Void) async {
        busy.insert(browser)
        await model.perform(context, op)
        busy.remove(browser)
        await refresh()
    }

    /// Step-by-step extension installation instructions.
    nonisolated static func instructions(for browser: BrowserKind) -> [String] {
        switch browser {
        case .chrome:
            return [
                "Click “Reveal Extension Folder” to show the bundled extension.",
                "In Chrome, open chrome://extensions.",
                "Turn on Developer mode (top-right corner).",
                "Click “Load unpacked” and choose the revealed folder.",
                "Install the native host above so Chrome can reach Nexus.",
            ]
        case .firefox:
            return [
                "Click “Reveal Extension Folder” to show the bundled extension.",
                "In Firefox, open about:debugging.",
                "Choose “This Firefox”.",
                "Click “Load Temporary Add-on…” and select manifest.json in the revealed folder.",
                "Install the native host above so Firefox can reach Nexus.",
            ]
        case .safari:
            return [
                "Open Safari Settings and choose Extensions.",
                "Enable “Nexus Download Manager”.",
                "For unsigned builds, first enable Develop → Allow Unsigned Extensions (turn on the Develop menu in Safari Settings → Advanced).",
            ]
        }
    }
}
