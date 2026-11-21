import Testing
import Foundation
import AppKit
import SwiftUI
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
        let panel = try #require(NSApp.windows.compactMap { $0 as? NSPanel }.first { $0.title == "Download File" })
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
        // K4: the newest prompt is the one that gets the keyboard after activation.
        #expect(model.promptPresenter.promptToFocus?.title == "Download Audio")
        #expect(model.focusOpenPrompt())
        model.promptPresenter.closeAll()
        #expect(await eventually { model.promptPresenter.openCount == 0 })
    }

    @Test func panelsSheetsAndPopUpsAreNotRegularWindows() {
        let regular = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
        let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
        let prompt = PromptPanel(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
        #expect(DownloadPromptPresenter.isDocumentWindow(regular))
        #expect(!DownloadPromptPresenter.isDocumentWindow(panel), "open/save panels, menu-bar window")
        #expect(!DownloadPromptPresenter.isDocumentWindow(prompt))
        let menuBarLike = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
        menuBarLike.level = .popUpMenu
        #expect(!DownloadPromptPresenter.isDocumentWindow(menuBarLike), "menu-bar extra / popover-style windows")
    }

    @Test func noRestoreTargetWithoutAnotherApp() async throws {
        let env = try TestEnvironment.make()
        let model = await env.startedModel()
        model.presentDownloadPrompt(url: try #require(URL(string: "https://x.example/a.zip")), referrer: nil, fileName: "a.zip")
        // In tests the frontmost app is not another app we took the keyboard from, or it is the
        // test runner itself; either way closing must clear the target.
        model.promptPresenter.closeAll()
        #expect(await eventually { model.promptPresenter.openCount == 0 })
        #expect(model.promptPresenter.appToRestore == nil)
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

@Suite("Media pop-up sizes (B3)")
struct MediaSizeTests {
    @Test("Direct files get the browser-reported size, else a probed size; streams are untouched")
    func fill() async throws {
        let src = try #require(URL(string: "https://cdn.example/clip.mp4"))
        let other = try #require(URL(string: "https://cdn.example/other.m4a"))
        let variants = [
            MediaVariant(id: "a", kind: .directVideo, url: src, outputExtension: "mp4", label: "Original"),
            MediaVariant(id: "b", kind: .directAudio, url: other, outputExtension: "m4a", label: "Audio"),
            MediaVariant(id: "c", kind: .hls, url: src, outputExtension: "ts", label: "720p"),
        ]
        let filled = await MediaSheetViewModel.fillSizes(variants, knownSize: 4_000, sourceURL: src) { url in
            url == other ? 9_000 : nil
        }
        #expect(filled[0].estimatedSizeBytes == 4_000)
        #expect(filled[1].estimatedSizeBytes == 9_000)
        #expect(filled[2].estimatedSizeBytes == nil)
    }
}

@Suite("Media pop-up number formatting (B15)")
struct MediaFormattingTests {
    @Test func resolutionAndBitrateUsePlainDigits() {
        #expect(MediaSheet.resolutionText(width: 3840, height: 2160) == "3840×2160")
        #expect(MediaSheet.resolutionText(width: nil, height: 2160) == "—")
        #expect(MediaSheet.bitrateText(14_998_000) == "14998 kbps")
        #expect(MediaSheet.bitrateText(nil) == "—")
    }
}

@Suite("Download list layout (U1)")
struct DownloadListLayoutTests {
    @Test func columnsFitTheDefaultWindowWithoutSidewaysScrolling() {
        // Main window 1240 pt wide minus a 230 pt sidebar → about 1010 pt for the list; macOS adds about 17 pt per column gap.
        let columns = CGFloat(DownloadsScreen.idealWidths.count + 1)
        let needed = DownloadsScreen.nameMinWidth + DownloadsScreen.idealWidths.values.reduce(0, +) + columns * 17
        #expect(needed <= 1010)
        #expect(DownloadsScreen.idealWidths.keys.contains("Category"))
    }
}

@Suite("Plain-language media pop-up (B18)")
struct MediaWordingTests {
    @Test func titlesAndFormats() {
        #expect(MediaSheet.sheetTitle(.hls) == "Download Video")
        #expect(MediaSheet.sheetTitle(.directAudio) == "Download Audio")
        #expect(MediaSheet.formatText("avc1.64001f,mp4a.40.2") == "H.264 / AAC")
        #expect(MediaSheet.formatText("hvc1.1.6.L93,ec-3") == "HEVC / Dolby Digital Plus")
        #expect(MediaSheet.formatText(nil) == "—")
    }
}

@Suite("Single-quality stream pop-up (B21)")
struct SingleQualityTests {
    @Test func explainsInsteadOfShowingEmptyColumns() {
        let one = MediaVariant(id: "hls-media", kind: .hls, url: URL(string: "https://x/url_0/a.m3u8")!,
                               durationSeconds: 635, outputExtension: "ts", label: "One quality only · 10m 35s")
        let master = MediaVariant(id: "720", kind: .hls, url: URL(string: "https://x/720.m3u8")!, height: 720,
                                  outputExtension: "mp4", label: "720p")
        #expect(MediaSheet.isSingleQualityStream([one]))
        #expect(!MediaSheet.isSingleQualityStream([master]))
        #expect(MediaSheet.singleQualityNote.contains("choose a quality"))
    }
}

@Suite("Folder picker over pop-ups (U3)")
struct FolderPickerPlacementTests {
    @Test func floatingPopUpsGetAnAttachedPicker() {
        #expect(SystemActions.attachesAsSheet(hostLevel: .floating))
        #expect(SystemActions.attachesAsSheet(hostLevel: DownloadPromptPanelLevel.level))
        #expect(!SystemActions.attachesAsSheet(hostLevel: .normal))
    }
}

/// The level the download pop-ups use (kept in one place for the test above).
enum DownloadPromptPanelLevel { static let level = NSWindow.Level.floating }

@Suite("Live stream message (U5)")
struct LiveStreamMessageTests {
    @Test func liveIsExplainedPlainly() {
        let f = MediaSheet.friendlyFailure(NexusError.unsupported("live streams").errorDescription ?? "")
        #expect(f.title == "This Is a Live Broadcast")
        #expect(!f.message.contains("Unsupported"))
        #expect(MediaSheet.friendlyFailure("HTTP 404").title == "Couldn't Read This Video")
    }
}

@Suite("Recent Activity selection")
@MainActor
struct RecentActivitySelectionTests {
    @Test func clickCommandShift() {
        let ids: [Int64] = [10, 9, 8, 7, 6]
        #expect(RecentActivityList.select(9, in: ids, current: [], anchor: nil, command: false, shift: false) == [9])
        #expect(RecentActivityList.select(9, in: ids, current: [9], anchor: 9, command: false, shift: false) == [], "click again deselects")
        #expect(RecentActivityList.select(7, in: ids, current: [9], anchor: 9, command: true, shift: false) == [9, 7])
        #expect(RecentActivityList.select(7, in: ids, current: [9, 7], anchor: 9, command: true, shift: false) == [9])
        #expect(RecentActivityList.select(6, in: ids, current: [9], anchor: 9, command: false, shift: true) == [9, 8, 7, 6])
    }

    @Test func removingEntriesKeepsDownloads() async throws {
        let entries = (1...3).map { HistoryEntry(id: Int64($0), kind: .completed, title: "f\($0).zip", createdAt: Date()) }
        let env = TestEnvironment.make(history: entries)
        let model = await env.startedModel()
        defer { model.stop() }
        await model.refreshHistory()
        let before = model.recentHistory
        try #require(before.count >= 2)
        let downloadsBefore = model.downloads.rows.count
        await model.removeHistory(ids: [before[0].id])
        #expect(model.recentHistory.map(\.id) == before.dropFirst().map(\.id))
        #expect(model.downloads.rows.count == downloadsBefore)
    }
}

@Suite("Queue line (U2)")
struct QueueLineTests {
    @Test func notesTheGlobalCap() {
        #expect(SchedulerView.queueLine(active: 4, waiting: 2, queueLimit: 15, globalLimit: 4, running: true)
                == "4 downloading · 2 waiting · 15 at a time (Settings allows 4 in total) · Running")
        #expect(SchedulerView.queueLine(active: 0, waiting: 0, queueLimit: 4, globalLimit: 15, running: false)
                == "0 downloading · 0 waiting · 4 at a time · Stopped")
    }
}

@Suite("Hidden selections are never acted on (B28)")
@MainActor
struct HiddenSelectionTests {
    @Test func listCommandsUseOnlyTheVisibleList() {
        let d: Set<UUID> = [UUID(), UUID()]
        let t: Set<UUID> = [UUID()]
        #expect(NexusCommands.visibleSelection(screen: .dashboard, downloads: d, torrents: t).isEmpty)
        #expect(NexusCommands.visibleSelection(screen: .scheduler, downloads: d, torrents: t).isEmpty)
        #expect(Set(NexusCommands.visibleSelection(screen: .downloads(.all), downloads: d, torrents: t)) == d)
        #expect(Set(NexusCommands.visibleSelection(screen: .category(1), downloads: d, torrents: t)) == d)
        #expect(Set(NexusCommands.visibleSelection(screen: .torrents(.all), downloads: d, torrents: t)) == t)
    }

    @Test func removingSeveralEntriesAsksFirstAndKeepsFiles() async throws {
        let a = DownloadItem(url: URL(string: "https://x.example/a.zip")!, fileName: "a.zip", destinationDirectory: "/tmp", status: .completed)
        let b = DownloadItem(url: URL(string: "https://x.example/b.zip")!, fileName: "b.zip", destinationDirectory: "/tmp", status: .completed)
        let env = TestEnvironment.make(downloads: [a, b])
        let model = await env.startedModel()
        defer { model.stop() }
        model.requestRemoveDownloads([a.id, b.id], deleteFiles: false)
        let pending = try #require(model.coordinator.pendingDeletion)
        #expect(pending.deleteFiles == false)
        #expect(pending.title == "Remove 2 downloads from the list?")
        #expect(!(await env.downloads.calls.contains { $0.hasPrefix("remove") }), "nothing removed before confirming")
    }
}

@Suite("Add results never overwrite newer engine state (B29)")
@MainActor
struct StaleAddResultTests {
    @Test func completedStaysCompleted() {
        let store = DownloadStore()
        var done = DownloadItem(url: URL(string: "https://x.example/a.zip")!, fileName: "a.zip", destinationDirectory: "/tmp", status: .completed)
        _ = store.upsert(done)
        done.status = .queued          // the add call's older snapshot
        store.insertIfAbsent(done)
        #expect(store.row(done.id)?.item.status == .completed)
        let fresh = DownloadItem(url: URL(string: "https://x.example/b.zip")!, fileName: "b.zip", destinationDirectory: "/tmp", status: .queued)
        store.insertIfAbsent(fresh)
        #expect(store.row(fresh.id)?.item.status == .queued)
    }
}

@Suite("Bitrate column fits five-digit bitrates (U9)")
@MainActor
struct BitrateColumnTests {
    @Test func fits() {
        let text = MediaSheet.bitrateText(14_998_000) as NSString
        let width = text.size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)]).width
        #expect(width + 14 <= MediaSheet.bitrateColumnWidth, "\(width)")
    }
}

@Suite("Outstanding QA fixes (K1, L1)")
@MainActor
struct OutstandingQAFixTests {
    @Test func selectedRowsUseSelectedTextColor() {
        #expect(StatusBadge.foreground(tone: .info, prominence: .increased) == Color(nsColor: .alternateSelectedControlTextColor))
        #expect(StatusBadge.foreground(tone: .info, prominence: .standard) == StatusTone.info.color)
    }
    @Test func recentActivityListHeightIsBounded() {
        #expect(RecentActivityList.listHeight(rows: 0) == 52)
        #expect(RecentActivityList.listHeight(rows: 3) == 140)
        #expect(RecentActivityList.listHeight(rows: 25) == RecentActivityList.listHeight(rows: 8))
    }
}


@Suite("Download list fits the minimum window (W3)")
struct MinimumWindowListTests {
    @Test func allColumnsFitAt900() {
        // Minimum window 900 pt − sidebar 230 pt = 670 pt; about 12 pt per column gap.
        let gaps = CGFloat(DownloadsScreen.minWidths.count + 1) * DownloadsScreen.columnGap
        let needed = DownloadsScreen.nameMinWidth + DownloadsScreen.minWidths.values.reduce(0, +) + gaps
            + DownloadsScreen.listChrome
        #expect(needed <= 670, "\(needed)")
        #expect(DownloadsScreen.columnWidths(available: 670).count == 7, "all eight columns at the minimum window")
        #expect(Set(DownloadsScreen.minWidths.keys) == Set(DownloadsScreen.idealWidths.keys), "every column keeps a minimum")
    }

    @Test func columnWidthsAlwaysFitTheListArea() {
        for available: CGFloat in [670, 700, 800, 1010, 1400] {
            let w = DownloadsScreen.columnWidths(available: available)
            let total = DownloadsScreen.nameMinWidth + w.values.reduce(0, +)
                + CGFloat(w.count + 1) * DownloadsScreen.columnGap + DownloadsScreen.listChrome
            #expect(total <= max(available, 400), "available \(available): \(total)")
            for (k, v) in w { #expect(v >= DownloadsScreen.minWidths[k]! && v <= DownloadsScreen.idealWidths[k]!) }
        }
        #expect(DownloadsScreen.columnWidths(available: 2000) == DownloadsScreen.idealWidths)
    }

    @Test func nameTakesTheRestWithoutOverflow() {
        // Seen live at 1440 pt (list 1210 pt): Name stayed ~115 pt with ~320 pt empty beside it.
        for available: CGFloat in [250, 330, 670, 1010, 1210, 1800] {
            let w = DownloadsScreen.columnWidths(available: available)
            let name = DownloadsScreen.nameWidth(available: available, columns: w)
            #expect(name >= DownloadsScreen.nameMinWidth)
            let total = name + w.values.reduce(0, +) + CGFloat(w.count + 1) * DownloadsScreen.columnGap
                + DownloadsScreen.listChrome
            #expect(total <= available, "available \(available): \(total)")
            #expect(available - total < 1, "no spare width left unused at \(available)")
        }
        #expect(DownloadsScreen.nameWidth(available: 1210, columns: DownloadsScreen.columnWidths(available: 1210)) > 300)
        // 1440 pt window with the Details panel open leaves ~855 pt: Name shares the growth.
        #expect(DownloadsScreen.nameWidth(available: 855, columns: DownloadsScreen.columnWidths(available: 855)) > 150)
    }
}


@Suite("Details panel at the minimum window (W4)")
@MainActor
struct DetailsPanelLayoutTests {
    @Test func lowPriorityColumnsHideInsteadOfScrolling() {
        // 900 pt window − 230 pt sidebar − 340 pt Details panel ≈ 330–420 pt for the list.
        for available: CGFloat in [400, 420, 520] {
            let w = DownloadsScreen.columnWidths(available: available)
            for essential in ["Size", "Progress", "Status"] { #expect(w[essential] != nil, "\(essential) at \(available)") }
            let total = DownloadsScreen.nameMinWidth + w.values.reduce(0, +) + CGFloat(w.count + 1) * DownloadsScreen.columnGap + DownloadsScreen.listChrome
            #expect(total <= available, "\(available): \(total)")
        }
        #expect(DownloadsScreen.columnWidths(available: 420)["Date Added"] == nil, "least important column goes first")
        // Measured live: 900 pt window with the Details panel open leaves 330 pt for the list.
        let narrow = DownloadsScreen.columnWidths(available: 330)
        #expect(Set(narrow.keys) == ["Progress", "Status"], "\(narrow.keys)")
        let narrowTotal = DownloadsScreen.nameMinWidth + narrow.values.reduce(0, +)
            + CGFloat(narrow.count + 1) * DownloadsScreen.columnGap + DownloadsScreen.listChrome
        #expect(narrowTotal <= 330, "\(narrowTotal)")
        #expect(DownloadsScreen.columnWidths(available: 250).keys.sorted() == ["Progress"], "Name and Progress always stay")
        #expect(DownloadsScreen.columnWidths(available: 1010).count == 7, "all columns at the default size")
        let c = DownloadsTable.customization(visible: ["Size", "Progress", "Status"])
        #expect(c[visibility: "Date Added"] == .hidden)
        #expect(c[visibility: "Size"] != .hidden)
    }
}


@Suite("Keyboard hand-back after browser pop-ups (K5 review fixes)")
struct KeyboardHandBackTests {
    @Test func latestOtherAppBecomesTheRestoreTarget() {
        typealias P = DownloadPromptPresenter
        let nexus: pid_t = 100
        #expect(P.restoreTargetChanges(frontPID: 200, nexusPID: nexus, frontIsRegularApp: true), "another app in front")
        #expect(!P.restoreTargetChanges(frontPID: nexus, nexusPID: nexus, frontIsRegularApp: true),
                "Nexus in front (another pop-up has the keyboard): keep the earlier target")
        #expect(!P.restoreTargetChanges(frontPID: nil, nexusPID: nexus, frontIsRegularApp: true))
        #expect(!P.restoreTargetChanges(frontPID: 300, nexusPID: nexus, frontIsRegularApp: false),
                "clipboard manager / launcher / menu-bar agent: no window to give the keyboard back to")
    }

    @Test func onlyUserInputInARegularNexusWindowCountsAsMovingOn() {
        typealias P = DownloadPromptPresenter
        #expect(P.countsAsMovingOn(windowIsDocumentWindow: true, eventType: .leftMouseDown, eventWindowIsPrompt: false),
                "click in the main window")
        #expect(P.countsAsMovingOn(windowIsDocumentWindow: true, eventType: .keyDown, eventWindowIsPrompt: false))
        #expect(!P.countsAsMovingOn(windowIsDocumentWindow: false, eventType: .leftMouseDown, eventWindowIsPrompt: true),
                "click in a pop-up")
        #expect(!P.countsAsMovingOn(windowIsDocumentWindow: false, eventType: .keyDown, eventWindowIsPrompt: false),
                "open panel / New Folder sheet / menu-bar window")
        #expect(!P.countsAsMovingOn(windowIsDocumentWindow: true, eventType: .keyDown, eventWindowIsPrompt: true),
                "Return in a pop-up closed it and AppKit made the main window key")
        #expect(!P.countsAsMovingOn(windowIsDocumentWindow: true, eventType: nil, eventWindowIsPrompt: false),
                "activation restored the main window")
        #expect(!P.countsAsMovingOn(windowIsDocumentWindow: true, eventType: .appKitDefined, eventWindowIsPrompt: false))
    }

    @Test func returnIsIgnoredRightAfterAPopUpGetsTheKeyboard() {
        let g = PromptPanel.returnGuardInterval
        func swallows(_ code: UInt16, _ mods: NSEvent.ModifierFlags = [], repeat r: Bool = false, after t: TimeInterval) -> Bool {
            PromptPanel.swallowsReturn(keyCode: code, modifiers: mods, isRepeat: r, secondsSinceFirstKey: t)
        }
        #expect(swallows(36, after: 0.1), "Return")
        #expect(swallows(76, after: 0.1), "keypad Enter")
        #expect(swallows(36, [.shift], after: 0.1))
        #expect(!swallows(36, after: g + 0.01), "after the guard")
        #expect(swallows(36, repeat: true, after: 10), "a held (auto-repeating) Return never confirms a pop-up")
        #expect(!swallows(53, after: 0), "Escape always works")
        #expect(!swallows(48, after: 0), "Tab always works")
        #expect(!swallows(36, [.command], after: 0))
    }
}

@Suite("Return in the browser pop-up's URL field (K5)")
@MainActor
struct ReturnSubmitsTests {
    @Test func onlyForUnchangedBrowserURLs() async throws {
        let env = try TestEnvironment.make()
        let model = await env.startedModel()
        defer { model.stop() }
        let browser = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(
            url: "https://files.example.com/a.zip", referrer: nil, fileName: nil, source: .browser, probeOnOpen: true))
        #expect(browser.returnSubmitsFromURLField)
        browser.urlText = "https://files.example.com/b.zip"
        #expect(!browser.returnSubmitsFromURLField, "edited URL: Return only fills in the name")
        let manual = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://files.example.com/a.zip"))
        #expect(!manual.returnSubmitsFromURLField, "⌘N dialog unchanged")
    }
}
