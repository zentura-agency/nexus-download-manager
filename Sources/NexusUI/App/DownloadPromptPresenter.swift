import AppKit
import SwiftUI
import NexusCore

/// IDM-style pop-up windows for downloads taken over from a browser and for media found on a
/// page. Each prompt is a small floating panel that appears in front of every app — even when
/// Nexus has no open window — reusing the Add Download and Media sheet content.
///
/// The panel floats above other apps' windows while it is open, closes itself when the user
/// chooses Download / Later / Cancel, and follows the app theme (NSApp.appearance).
@MainActor
final class DownloadPromptPresenter {
    private var panels: [NSPanel] = []
    private var closeObservers: [ObjectIdentifier: any NSObjectProtocol] = [:]
    private var activationObserver: (any NSObjectProtocol)?
    /// K5: the app (usually the browser) that had the keyboard before a pop-up took it; it gets
    /// the keyboard back when the last pop-up closes.
    private var previousApp: NSRunningApplication?
    /// Set when, while a pop-up is open, the user deliberately goes to another Nexus window
    /// (click or keystroke there); the keyboard then stays in Nexus when the pop-ups close.
    private var userMovedOn = false
    private var keyWindowObserver: (any NSObjectProtocol)?

    /// K4: the newest prompt should receive the keyboard (Return = Download, Escape = Cancel).
    /// Opening a nexusdm:// link activates Nexus *after* the prompt appears, and activation hands
    /// key status back to the main window; take it back for the prompt.
    var promptToFocus: NSPanel? { panels.last { $0.isVisible } }

    private func observeActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusNewestPrompt() }
        }
    }

    func focusNewestPrompt() {
        guard let panel = promptToFocus, !panel.isKeyWindow else { return }
        panel.makeKeyAndOrderFront(nil)
    }

    /// Number of prompts currently on screen (tests and diagnostics).
    var openCount: Int { panels.count }

    func present(_ sheet: ActiveSheet, model: AppModel, title: String) {
        // Non-activating, all-Spaces panel (like Spotlight): it appears on top of whatever the user
        // is doing — including a full-screen browser — and takes keyboard focus without switching
        // Spaces to wherever Nexus's main window lives.
        let panel = PromptPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
                                styleMask: [.titled, .closable, .fullSizeContentView, .utilityWindow, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.title = title
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = Self.collectionBehavior
        panel.becomesKeyOnlyIfNeeded = false

        let close = PromptCloseAction { [weak panel] in panel?.close() }
        let content = SheetRouter(model: model, sheet: sheet)
            .environment(\.promptClose, close)
            .padding(.top, 8)
        let hosting = NSHostingView(rootView: content)
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)

        // Cascade multiple prompts instead of stacking them exactly.
        if let last = panels.last {
            panel.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 28, y: last.frame.maxY - 28))
        } else {
            panel.center()
        }
        let id = ObjectIdentifier(panel)
        closeObservers[id] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.forget(id) }
        }
        panels.append(panel)
        // B1: the panel is ordered onto the *current* Space first (it joins all Spaces), so the
        // activation below finds a Nexus window here and does not switch to Nexus's main-window
        // Space. K5: activation is what routes the keyboard to the panel while the browser was in
        // front. Only the panel comes forward (no other Nexus windows).
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        takeKeyboard(for: panel)
        observeActivation()
        // The app may become active a moment later (URL-scheme launch); re-assert after that.
        DispatchQueue.main.async { [weak self] in self?.focusNewestPrompt() }
        NexusLog.ui.info("Presented download prompt: \(title, privacy: .public)")
    }

    private func forget(_ id: ObjectIdentifier) {
        panels.removeAll { ObjectIdentifier($0) == id }
        if let observer = closeObservers.removeValue(forKey: id) {
            NotificationCenter.default.removeObserver(observer)
        }
        if panels.isEmpty { returnKeyboard() }
    }

    private func takeKeyboard(for panel: NSPanel) {
        let front = NSWorkspace.shared.frontmostApplication
        let nexusPID = ProcessInfo.processInfo.processIdentifier
        // Review fix: the most recent other app wins (pop-ups from two browsers can overlap); when
        // Nexus itself is in front (another pop-up has the keyboard) the existing target stays.
        if Self.restoreTargetChanges(frontPID: front?.processIdentifier, nexusPID: nexusPID) {
            previousApp = front
            userMovedOn = false
        }
        observeKeyWindows()
        guard !NSApp.isActive else { return }
        NSRunningApplication.current.activate(options: [])
        panel.makeKeyAndOrderFront(nil)
    }

    /// Review fix: "moved on" is decided while the pop-up is open. When the pop-up closes it is
    /// itself still the key window, so looking at the key window then can't tell.
    private func observeKeyWindows() {
        guard keyWindowObserver == nil else { return }
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            let windowIsPrompt = note.object is PromptPanel
            MainActor.assumeIsolated {
                guard let self, !self.panels.isEmpty else { return }
                let event = NSApp.currentEvent
                if Self.countsAsMovingOn(windowIsPrompt: windowIsPrompt, eventType: event?.type,
                                         eventWindowIsPrompt: event?.window is PromptPanel) {
                    self.userMovedOn = true
                }
            }
        }
    }

    /// True when the app in front is another app, which then becomes the app to give the keyboard back to.
    nonisolated static func restoreTargetChanges(frontPID: pid_t?, nexusPID: pid_t) -> Bool {
        guard let frontPID else { return false }
        return frontPID != nexusPID
    }

    /// A Nexus window other than a pop-up became key because of the user's own click or keystroke
    /// in it. Key changes caused by activation, or by input in a pop-up (e.g. Return closing it and
    /// AppKit picking the next window), don't count.
    nonisolated static func countsAsMovingOn(windowIsPrompt: Bool, eventType: NSEvent.EventType?,
                                             eventWindowIsPrompt: Bool) -> Bool {
        guard !windowIsPrompt, !eventWindowIsPrompt, let eventType else { return false }
        return [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].contains(eventType)
    }

    /// Gives the keyboard back to the app that had it, if Nexus still has it and the user hasn't
    /// moved on to another Nexus window.
    private func returnKeyboard() {
        defer { previousApp = nil; userMovedOn = false }
        guard let previous = previousApp, !previous.isTerminated, NSApp.isActive, !userMovedOn else { return }
        previous.activate(options: [])
    }

    /// Test hook: whether closing the last pop-up would keep the keyboard in Nexus.
    var keepsKeyboardInNexus: Bool { userMovedOn }

    /// Test hook: the app that will get the keyboard back.
    var appToRestore: NSRunningApplication? { previousApp }

    /// Shown on every Space, including full-screen apps' Spaces.
    static let collectionBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    func closeAll() {
        for panel in panels { panel.close() }
    }
}

/// A panel that can become key (receive typing) without activating the app.
final class PromptPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

extension AppModel {
    /// Shows the IDM-style "Download File Info" pop-up for a download taken over from a browser.
    /// The form is prefilled and probed immediately (size, resumability); the user can rename,
    /// pick a folder/category/queue, then choose **Download** (start now) or **Add** (later), or Cancel.
    /// Cookies and headers are passed to the engine, which stores cookies in the Keychain.
    public func presentDownloadPrompt(url: URL, referrer: URL?, fileName: String?,
                                      headers: [HTTPHeader] = [], cookies: String? = nil) {
        let prefill = AddDownloadPrefill(url: url.absoluteString, referrer: referrer, fileName: fileName,
                                         headers: headers, cookies: cookies, source: .browser,
                                         probeOnOpen: true, allowDuplicate: true)
        promptPresenter.present(.addDownload(prefill), model: self, title: "Download File")
    }

    /// K4: gives the keyboard to the newest open pop-up. Returns false when none is open.
    @discardableResult
    public func focusOpenPrompt() -> Bool {
        guard promptPresenter.openCount > 0 else { return false }
        promptPresenter.focusNewestPrompt()
        return true
    }

    /// Shows the batch pop-up (link list with range expansion) so links sent from a web page or the
    /// Safari extension are confirmed before anything starts.
    public func presentBatchPrompt(urls: [URL]) {
        promptPresenter.present(.batchAdd(urls.map(\.absoluteString).joined(separator: "\n")), model: self,
                                title: "Download Links from a Page")
    }

    /// Shows the media pop-up (quality / rendition picker) for media found on a web page.
    public func presentMediaPrompt(_ candidate: MediaCandidate) {
        promptPresenter.present(.media(candidate), model: self,
                                title: candidate.kind == .directAudio ? "Download Audio" : "Download Video")
    }
}
