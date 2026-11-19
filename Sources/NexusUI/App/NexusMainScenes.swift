import SwiftUI
import AppKit
import NexusCore

/// All scenes of the app: the main window (`id: "main"`), the Settings window, and the menu bar
/// extra (shown while `settings.general.keepRunningInMenuBar` is on), plus the menu commands.
///
/// Use it from the executable's `App`:
/// ```swift
/// var body: some Scene { NexusMainScenes(model: model) }
/// ```
public struct NexusMainScenes: Scene {
    private let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some Scene {
        Window("Nexus Download Manager", id: MainWindow.id) {
            MainView(model: model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1240, height: 780)
        .windowResizability(.contentMinSize)
        .commands { NexusCommands(model: model) }

        Settings {
            SettingsView(model: model)
        }

        MenuBarExtra(isInserted: menuBarInserted) {
            MenuBarContent(model: model)
        } label: {
            Label("Nexus Download Manager", systemImage: "arrow.down.circle")
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarInserted: Binding<Bool> {
        let model = self.model
        return Binding(get: { model.settings.general.keepRunningInMenuBar },
                       set: { inserted in
                           guard inserted != model.settings.general.keepRunningInMenuBar else { return }
                           Task { await model.updateSettings { $0.general.keepRunningInMenuBar = inserted } }
                       })
    }
}

/// Main window identifiers and helpers.
@MainActor
enum MainWindow {
    static let id = "main"

    /// Gives keyboard focus to the toolbar search field of the key window (⌘F).
    @discardableResult
    static func focusSearchField() -> Bool {
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow,
              let toolbar = window.toolbar else { return false }
        for item in toolbar.items {
            if let search = item as? NSSearchToolbarItem {
                return window.makeFirstResponder(search.searchField)
            }
            if let field = item.view.flatMap(findSearchField) {
                return window.makeFirstResponder(field)
            }
        }
        return false
    }

    private static func findSearchField(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField { return field }
        for sub in view.subviews {
            if let found = findSearchField(in: sub) { return found }
        }
        return nil
    }
}

/// Menu bar commands (File, Edit › Find, View › Theme, Downloads).
struct NexusCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    private var isTorrentContext: Bool {
        if case .torrents = model.coordinator.selection { return true }
        return false
    }

    /// B28: list commands act only on the list that is on screen. On the Dashboard, Scheduler,
    /// Statistics etc. a selection made earlier in a list is out of sight and must not be used.
    private var selectedIDs: [UUID] {
        Self.visibleSelection(screen: model.coordinator.selection,
                              downloads: model.coordinator.downloadSelection,
                              torrents: model.coordinator.torrentSelection)
    }

    nonisolated static func visibleSelection(screen: SidebarItem?, downloads: Set<UUID>, torrents: Set<UUID>) -> [UUID] {
        switch screen {
        case .downloads, .category: return Array(downloads)
        case .torrents: return Array(torrents)
        default: return []
        }
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Download…") { present(.addDownload(AddDownloadPrefill())) }
                .keyboardShortcut("n")
            Button("Batch Download…") { present(.batchAdd("")) }
                .keyboardShortcut("b")
            Button("Open Torrent…") {
                showMainWindow()
                Task {
                    let urls = await SystemActions.chooseFiles(title: "Open Torrent", types: [.torrentFile], multiple: true)
                    if !urls.isEmpty { model.handleOpen(urls: urls) }
                }
            }
            .keyboardShortcut("o")
            Button("Add Magnet Link…") {
                let clip = SystemActions.pasteboardString()?.trimmingCharacters(in: .whitespacesAndNewlines)
                let magnet = clip?.lowercased().hasPrefix("magnet:") == true ? clip : nil
                present(.addTorrent(AddTorrentPrefill(magnet: magnet, files: [])))
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .textEditing) {
            Button("Find…") {
                if !MainWindow.focusSearchField() { NSSound.beep() }
            }
            .keyboardShortcut("f")
        }
        CommandGroup(after: .toolbar) {
            Picker("Theme", selection: Binding(get: { model.settings.general.theme },
                                               set: { theme in Task { await model.selectTheme(theme) } })) {
                ForEach(AppTheme.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.menu)
            Divider()
        }
        CommandMenu("Downloads") {
            Button("Pause All") { Task { await model.pauseAll() } }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Resume All") { Task { await model.resumeAll() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Retry Failed Downloads") { Task { await model.retryFailed() } }
            Divider()
            Button("Pause or Resume Selected") {
                let ids = selectedIDs
                Task { isTorrentContext ? await model.toggleTorrents(ids) : await model.toggleDownloads(ids) }
            }
            .disabled(selectedIDs.isEmpty)
            Button("Retry Selected") { Task { await model.retryDownloads(selectedIDs) } }
                .keyboardShortcut("r")
                .disabled(isTorrentContext || selectedIDs.isEmpty)
            Button("Remove Selected") {
                if isTorrentContext {
                    model.requestRemoveTorrents(selectedIDs, deleteFiles: false)
                } else {
                    model.requestRemoveDownloads(selectedIDs, deleteFiles: false)
                }
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(selectedIDs.isEmpty)
            Button("Show Details") {
                showMainWindow()
                if case .downloads = model.coordinator.selection {} else if case .category = model.coordinator.selection {} else {
                    model.coordinator.selection = .downloads(.all)
                }
                model.coordinator.showDownloadInspector.toggle()
            }
            .keyboardShortcut("i")
        }
    }

    private func showMainWindow() {
        openWindow(id: MainWindow.id)
        NSApplication.shared.activate()
    }

    private func present(_ sheet: ActiveSheet) {
        showMainWindow()
        model.coordinator.present(sheet)
    }
}

/// Content of the menu bar extra.
struct MenuBarContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let m = model.metrics
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Nexus Download Manager").font(Typography.sectionTitle)
            HStack(spacing: Spacing.l) {
                SpeedLabel(bytesPerSecond: m.totalDownloadSpeed, direction: .down)
                SpeedLabel(bytesPerSecond: m.uploadSpeed, direction: .up)
            }
            Text("\(m.activeDownloads) download\(m.activeDownloads == 1 ? "" : "s") and \(m.activeTorrents) torrent\(m.activeTorrents == 1 ? "" : "s") active")
                .font(Typography.caption)
                .foregroundStyle(Palette.secondaryLabel)
            Divider()
            HStack {
                Button { Task { await model.pauseAll() } } label: { Label("Pause All", systemImage: "pause.fill") }
                Button { Task { await model.resumeAll() } } label: { Label("Resume All", systemImage: "play.fill") }
            }
            Button {
                openMain()
                model.coordinator.present(.addDownload(AddDownloadPrefill()))
            } label: {
                Label("Add URL…", systemImage: "plus")
            }
            Button {
                openMain()
            } label: {
                Label("Open Nexus", systemImage: "macwindow")
            }
            Divider()
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit Nexus", systemImage: "power")
            }
            .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .padding(Spacing.l)
        .frame(width: 280, alignment: .leading)
    }

    private func openMain() {
        openWindow(id: MainWindow.id)
        NSApplication.shared.activate()
    }
}
