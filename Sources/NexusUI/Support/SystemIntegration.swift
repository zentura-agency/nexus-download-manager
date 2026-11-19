import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import NexusCore

/// Launch-at-login registration through `SMAppService.mainApp`.
enum LoginItem {
    /// Registration requires running from a signed `.app` bundle.
    static var isSupported: Bool { NotificationManager.isAvailable }

    static var unsupportedReason: String {
        "Launch at login is available when Nexus runs from its application bundle."
    }

    static var isEnabled: Bool {
        guard isSupported else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    static var requiresApproval: Bool {
        guard isSupported else { return false }
        return SMAppService.mainApp.status == .requiresApproval
    }

    /// Registers or unregisters the app as a login item.
    static func setEnabled(_ enabled: Bool) throws {
        guard isSupported else { throw NexusError.unsupported(unsupportedReason) }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Finder, pasteboard and open/save panel helpers. Panels are presented asynchronously
/// (never `runModal`) so the main thread keeps processing events.
@MainActor
enum SystemActions {
    static func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    /// Reveals `url` in Finder, falling back to its parent directory when it does not exist.
    static func reveal(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let parent = url.deletingLastPathComponent()
            NSWorkspace.shared.open(parent)
        }
    }

    static func copyToPasteboard(_ string: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
    }

    static func pasteboardString() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    /// Lets the user pick a directory.
    static func chooseDirectory(title: String, startingAt path: String? = nil) async -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let path, !path.isEmpty { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        return await run(panel).first
    }

    /// Lets the user pick files of the given types.
    static func chooseFiles(title: String, types: [UTType], multiple: Bool) async -> [URL] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = multiple
        panel.allowedContentTypes = types
        return await run(panel)
    }

    /// Lets the user pick a destination file.
    static func chooseSaveLocation(title: String, suggestedName: String, types: [UTType]) async -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = types
        panel.canCreateDirectories = true
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }

    private static func run(_ panel: NSOpenPanel) async -> [URL] {
        await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.urls : [])
            }
        }
    }
}

extension UTType {
    /// BitTorrent metadata files.
    static var torrentFile: UTType {
        UTType(filenameExtension: "torrent") ?? UTType(importedAs: "org.bittorrent.torrent")
    }

    /// SQLite database files (backups).
    static var nexusDatabase: UTType {
        UTType(filenameExtension: "sqlite") ?? .data
    }
}
