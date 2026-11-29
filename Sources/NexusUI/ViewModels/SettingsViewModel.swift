import Foundation
import Observation
import SwiftUI
import NexusCore

/// Settings window state. Every control binds through ``binding(_:)``, which persists through
/// `SettingsService.update` (via ``AppModel/updateSettings(_:)``) and applies the change live.
@MainActor @Observable
final class SettingsViewModel {
    let model: AppModel

    // Proxy password entry (never persisted here; handed to the composition root's hook).
    var proxyPassword = ""
    private(set) var isSavingPassword = false

    // Database maintenance.
    private(set) var databaseSize: Int64?
    private(set) var migrations: [String] = []
    private(set) var integrityResult: String?
    private(set) var busyOperation: String?
    var pendingRestoreURL: URL?

    init(model: AppModel) {
        self.model = model
    }

    var settings: AppSettings { model.settings }
    var updaterAvailable: Bool { model.services.updater.isAvailable }
    var canSavePassword: Bool { model.savePassword != nil }

    /// Two-way binding to a settings value that persists on every change.
    func binding<T: Equatable & Sendable>(_ keyPath: any WritableKeyPath<AppSettings, T> & Sendable) -> Binding<T> {
        let model = self.model
        return Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { newValue in
                guard model.settings[keyPath: keyPath] != newValue else { return }
                Task { await model.updateSettings { $0[keyPath: keyPath] = newValue } }
            })
    }

    /// Binding that edits a string list as comma-separated text.
    func listBinding(_ keyPath: any WritableKeyPath<AppSettings, [String]> & Sendable) -> Binding<String> {
        let model = self.model
        return Binding(
            get: { model.settings[keyPath: keyPath].joined(separator: ", ") },
            set: { text in
                let list = Self.parseList(text)
                guard model.settings[keyPath: keyPath] != list else { return }
                Task { await model.updateSettings { $0[keyPath: keyPath] = list } }
            })
    }

    nonisolated static func parseList(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Theme binding (applied through ``ThemeManager`` and persisted).
    var themeBinding: Binding<AppTheme> {
        let model = self.model
        return Binding(get: { model.settings.general.theme },
                       set: { theme in Task { await model.selectTheme(theme) } })
    }

    var launchAtLoginBinding: Binding<Bool> {
        let model = self.model
        return Binding(get: { model.settings.general.launchAtLogin },
                       set: { enabled in Task { await model.setLaunchAtLogin(enabled) } })
    }

    var automaticUpdatesBinding: Binding<Bool> { binding(\.privacy.checkForUpdates) }

    // MARK: Folders

    func chooseDefaultDownloadFolder() async {
        let current = settings.general.defaultDownloadDirectory
        guard let url = await SystemActions.chooseDirectory(title: "Default Download Folder", startingAt: current) else { return }
        await model.updateSettings { $0.general.defaultDownloadDirectory = url.path }
    }

    func chooseTorrentSavePath() async {
        guard let url = await SystemActions.chooseDirectory(title: "Default Torrent Folder",
                                                            startingAt: settings.torrents.defaultSavePath) else { return }
        await model.updateSettings { $0.torrents.defaultSavePath = url.path }
    }

    func openDataFolder() {
        let root = model.services.paths.root
        if !SystemActions.open(root) {
            model.coordinator.report(NexusError.notFound(root.path), context: "Open data folder")
        }
    }

    // MARK: Proxy password

    func saveProxyPassword() async {
        isSavingPassword = true
        defer { isSavingPassword = false }
        if await model.saveProxyPassword(proxyPassword) {
            proxyPassword = ""
            model.coordinator.inform("Proxy password", "Saved to the Keychain.", style: .success)
        }
    }

    func removeProxyPassword() async {
        isSavingPassword = true
        defer { isSavingPassword = false }
        proxyPassword = ""
        _ = await model.saveProxyPassword("")
    }

    // MARK: Database

    func loadDatabaseInfo() async {
        databaseSize = await model.services.database.databaseSizeBytes()
        do {
            migrations = try await model.services.database.appliedMigrations()
        } catch {
            model.coordinator.report(error, context: "Reading migrations")
        }
    }

    func backup() async {
        let name = "Nexus Backup \(Self.backupStamp(Date())).sqlite"
        guard let url = await SystemActions.chooseSaveLocation(title: "Back Up Database", suggestedName: name, types: [.nexusDatabase]) else { return }
        await runDatabase("Backup") {
            try await self.model.services.database.backup(to: url)
            self.model.coordinator.inform("Backup complete", url.lastPathComponent, style: .success)
        }
    }

    /// Asks for a backup file; the restore itself runs after confirmation (``confirmRestore()``).
    func chooseRestoreFile() async {
        let urls = await SystemActions.chooseFiles(title: "Restore Database", types: [.nexusDatabase, .data], multiple: false)
        pendingRestoreURL = urls.first
    }

    func confirmRestore() async {
        guard let url = pendingRestoreURL else { return }
        pendingRestoreURL = nil
        await runDatabase("Restore") {
            try await self.model.services.database.restore(from: url)
            _ = try await self.model.services.settings.load()
            await self.model.reloadAll()
            self.model.coordinator.inform("Database restored", "Data was reloaded from \(url.lastPathComponent).", style: .success)
        }
        await loadDatabaseInfo()
    }

    func integrityCheck() async {
        await runDatabase("Integrity check") {
            self.integrityResult = try await self.model.services.database.integrityCheck()
        }
    }

    func vacuum() async {
        await runDatabase("Vacuum") {
            try await self.model.services.database.vacuum()
        }
        await loadDatabaseInfo()
    }

    private func runDatabase(_ name: String, _ op: () async throws -> Void) async {
        busyOperation = name
        await model.perform(name, op)
        busyOperation = nil
    }

    nonisolated static func backupStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        return f.string(from: date)
    }

    func checkForUpdatesNow() async {
        await model.services.updater.checkForUpdates()
    }

    /// Outbound network connections the app can make (shown in Privacy).
    nonisolated static let networkConnections: [(title: String, detail: String)] = [
        ("Downloads", "Connections to the servers of URLs you add (HTTP, HTTPS, FTP, HLS/DASH media)."),
        ("BitTorrent", "Trackers, DHT, peer exchange and local peer discovery for torrents you add."),
        ("Port mapping", "UPnP / NAT-PMP requests to your router, only when enabled in BitTorrent settings."),
        ("Proxy", "Your configured proxy server, when one is set."),
        ("Update checks", "About once a day, the appcast of the newest release on github.com (on by default; turn off above)."),
        ("Site videos", "yt-dlp, Deno and ffmpeg from their official releases (GitHub, ffmpeg.martin-riedl.de) when you install them; the video sites you open."),
        ("Folder pages", "The web page you ask Nexus to list files from (Batch Download \u{2192} Find Files on This Page)."),
        ("Browser extensions", "Local-only IPC with the Nexus browser extensions; nothing leaves your Mac."),
    ]
}
