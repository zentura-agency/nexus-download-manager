import AppKit
import SwiftUI
import NexusCore
import NexusUI
import NexusBrowserBridge

/// Application lifecycle: starts services after launch, routes URLs and documents, and performs
/// an orderly shutdown (download progress flushed, torrent resume data saved) before quitting.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var container: DependencyContainer? { AppBootstrap.container }
    private var model: AppModel? { AppBootstrap.model }
    private var pendingURLs: [URL] = []
    private var servicesStarted = false
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let container, let model else { return }
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            let problems = await container.startServices()
            await model.start()
            servicesStarted = true
            if !problems.isEmpty { presentStartupProblems(problems) }
            let urls = pendingURLs
            pendingURLs.removeAll()
            if !urls.isEmpty { route(urls) }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard servicesStarted else {
            pendingURLs.append(contentsOf: urls)
            return
        }
        route(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { ApplicationLifecycleManager.showMainWindow() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        model?.shouldTerminateAfterLastWindowClosed ?? true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let container, !terminating else { return .terminateNow }
        terminating = true
        model?.stop()
        Task { @MainActor in
            await container.shutdown()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func route(_ urls: [URL]) {
        guard let container, let model else { return }
        var forUI: [URL] = []
        for url in urls {
            if url.scheme?.lowercased() == AppPaths.urlScheme {
                Task {
                    let result = await container.browser.handle(urlSchemeRequest: url)
                    if case .failure(let error) = result {
                        NexusLog.app.error("nexusdm URL rejected: \(error.localizedDescription, privacy: .public)")
                    }
                    await MainActor.run {
                        // K4: a link that opened a pop-up keeps the keyboard there (Return = Download,
                        // Escape = Cancel); the main window comes forward only when nothing else did.
                        if !model.focusOpenPrompt() { ApplicationLifecycleManager.showMainWindow() }
                    }
                }
            } else {
                forUI.append(url)
            }
        }
        if !forUI.isEmpty {
            ApplicationLifecycleManager.showMainWindow()
            model.handleOpen(urls: forUI)
        }
    }

    private func presentStartupProblems(_ problems: [String]) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some parts of Nexus could not start"
        alert.informativeText = problems.joined(separator: "\n\n")
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// Window/activation helpers and system sleep/wake observation.
@MainActor
enum ApplicationLifecycleManager {
    static func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Logs sleep/wake. Connections dropped by sleep are retried by the engines (retry policy and
    /// reachability waiting), so no state change is needed here.
    static func observeSystemPower() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            NexusLog.app.info("system will sleep")
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            NexusLog.app.info("system did wake")
        }
    }
}
