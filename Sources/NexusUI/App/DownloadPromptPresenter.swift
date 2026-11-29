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
    private var appSwitchObserver: (any NSObjectProtocol)?
    /// The Nexus window AppKit made key only because a pop-up closed (input was in the pop-up);
    /// that is not the user moving on, so the close-time check ignores it.
    private var windowKeyedByPromptClose: ObjectIdentifier?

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
        if Self.restoreTargetChanges(frontPID: front?.processIdentifier, nexusPID: nexusPID,
                                     frontIsRegularApp: front?.activationPolicy == .regular) {
            previousApp = front
            userMovedOn = false
        }
        observeKeyWindows()
        guard !NSApp.isActive else { return }
        NSRunningApplication.current.activate(options: [])
        panel.makeKeyAndOrderFront(nil)
    }

    /// Review fix: "moved on" is tracked while the pop-up is open (when a pop-up closes through its
    /// own buttons or keys it is itself the key window, so the close-time check alone can't tell),
    /// and real app switches while a pop-up is open update the app that gets the keyboard back.
    private func observeKeyWindows() {
        if keyWindowObserver == nil {
            keyWindowObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self, !self.panels.isEmpty, let window else { return }
                    let event = NSApp.currentEvent
                    let isDocument = Self.isDocumentWindow(window)
                    let fromPrompt = event?.window is PromptPanel
                    if Self.countsAsMovingOn(windowIsDocumentWindow: isDocument, eventType: event?.type,
                                             eventWindowIsPrompt: fromPrompt) {
                        self.userMovedOn = true
                        self.windowKeyedByPromptClose = nil
                    } else if !(window is PromptPanel) {
                        // AppKit picked this window (a pop-up closed, or activation); remember it so
                        // the close-time check doesn't mistake it for the user moving on.
                        self.windowKeyedByPromptClose = ObjectIdentifier(window)
                    }
                }
            }
        }
        if appSwitchObserver == nil {
            appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                let isRegular = app?.activationPolicy == .regular
                MainActor.assumeIsolated {
                    // Only regular apps: clipboard managers, launchers and menu-bar agents activate
                    // briefly and have no window to give the keyboard back to.
                    guard let self, !self.panels.isEmpty,
                          Self.restoreTargetChanges(frontPID: pid, nexusPID: ProcessInfo.processInfo.processIdentifier,
                                                    frontIsRegularApp: isRegular)
                    else { return }
                    self.previousApp = app
                    self.userMovedOn = false
                }
            }
        }
    }

    /// A regular Nexus window the user works in (main window, Settings), or a sheet on one (Add
    /// Download, Add Torrent): judged by the window at the root of the sheet chain. Pop-ups, other
    /// panels (and sheets on them, such as the Choose… picker and New Folder) and the menu-bar
    /// window don't count.
    static func isDocumentWindow(_ window: NSWindow) -> Bool {
        var root = window
        while let parent = root.sheetParent { root = parent }
        return !(root is NSPanel) && root.level == .normal
    }

    /// True when the app in front is another regular app, which then becomes the app to give the
    /// keyboard back to.
    nonisolated static func restoreTargetChanges(frontPID: pid_t?, nexusPID: pid_t, frontIsRegularApp: Bool) -> Bool {
        guard let frontPID, frontIsRegularApp else { return false }
        return frontPID != nexusPID
    }

    /// A regular Nexus window became key because of the user's own click or keystroke in it.
    /// Key changes caused by activation, or by input in a pop-up (e.g. Return closing it and AppKit
    /// picking the next window), don't count; neither do panels, sheets or the menu-bar window.
    nonisolated static func countsAsMovingOn(windowIsDocumentWindow: Bool, eventType: NSEvent.EventType?,
                                             eventWindowIsPrompt: Bool) -> Bool {
        guard windowIsDocumentWindow, !eventWindowIsPrompt, let eventType else { return false }
        return [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].contains(eventType)
    }

    /// Gives the keyboard back to the app that had it, if Nexus still has it and the user hasn't
    /// moved on to another Nexus window. Two signals: a click/keystroke in a regular Nexus window
    /// while the pop-up was open, or another visible Nexus window holding the keyboard right now
    /// (covers moves by ⌘`, menus or the Dock, when the pop-up then closes without being key).
    private func returnKeyboard() {
        defer { previousApp = nil; userMovedOn = false; windowKeyedByPromptClose = nil }
        guard let previous = previousApp, !previous.isTerminated, NSApp.isActive, !userMovedOn else { return }
        if let key = NSApp.keyWindow, !(key is PromptPanel), key.isVisible,
           ObjectIdentifier(key) != windowKeyedByPromptClose { return }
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

    /// R3 (review hardening): a page can open a pop-up at any moment, so a Return or Enter the
    /// user was already typing must not confirm it. Every pop-up ignores Return/Enter for a short
    /// moment after it first receives the keyboard, whichever control has focus, and always
    /// ignores an auto-repeating (held) Return. Later key changes (back from the folder picker,
    /// a click into the pop-up) don't re-arm it.
    nonisolated static let returnGuardInterval: TimeInterval = 0.6
    private var firstKeyedAt: Date?

    override func becomeKey() {
        super.becomeKey()
        if firstKeyedAt == nil { firstKeyedAt = Date() }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           Self.swallowsReturn(keyCode: event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat,
                               secondsSinceFirstKey: Date().timeIntervalSince(firstKeyedAt ?? Date())) {
            return
        }
        super.sendEvent(event)
    }

    /// Return (36) or keypad Enter (76) without ⌘/⌃/⌥: held down (repeat), or within the guard
    /// interval of the pop-up first getting the keyboard.
    nonisolated static func swallowsReturn(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool,
                                           secondsSinceFirstKey: TimeInterval) -> Bool {
        guard keyCode == 36 || keyCode == 76 else { return false }
        guard modifiers.intersection([.command, .control, .option]).isEmpty else { return false }
        return isRepeat || secondsSinceFirstKey < returnGuardInterval
    }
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
