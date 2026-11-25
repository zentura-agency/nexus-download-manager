import Foundation

/// Filesystem locations used by the application. All application data is local.
///
/// Default root: `~/Library/Application Support/NexusDownloadManager`.
/// Tests and benchmarks can override the root with the `NEXUS_DATA_DIR` environment
/// variable or by constructing `AppPaths(root:)` directly.
public struct AppPaths: Sendable, Hashable {
    public static let bundleIdentifier = "com.nexusdm.NexusDownloadManager"
    public static let appName = "NexusDownloadManager"
    public static let urlScheme = "nexusdm"
    public static let nativeMessagingHostName = "com.nexusdm.native_host"

    public let root: URL

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    /// Paths for the current process, honoring `NEXUS_DATA_DIR`.
    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> AppPaths {
        if let override = environment["NEXUS_DATA_DIR"], !override.isEmpty {
            return AppPaths(root: URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true))
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return AppPaths(root: base.appendingPathComponent(appName, isDirectory: true))
    }

    public var databaseURL: URL { root.appendingPathComponent("database.sqlite") }
    public var backupsDirectory: URL { root.appendingPathComponent("Backups", isDirectory: true) }
    /// .torrent metadata and fast-resume blobs (referenced from SQLite).
    public var torrentsDirectory: URL { root.appendingPathComponent("Torrents", isDirectory: true) }
    public var logsDirectory: URL { root.appendingPathComponent("Logs", isDirectory: true) }
    public var ipcDirectory: URL { root.appendingPathComponent("IPC", isDirectory: true) }
    /// Unix domain socket used by the native messaging host. Must stay < 104 bytes.
    public var ipcSocketURL: URL { ipcDirectory.appendingPathComponent("nexus.sock") }
    public var temporaryDirectory: URL { root.appendingPathComponent("Temp", isDirectory: true) }
    /// Separately downloaded site tools (yt-dlp, Deno, ffmpeg), one folder per tool and version.
    public var toolsDirectory: URL { root.appendingPathComponent("Tools", isDirectory: true) }
    /// Private HOME, cache and temp folders for site tool child processes.
    public var toolsRuntimeDirectory: URL { root.appendingPathComponent("ToolsRuntime", isDirectory: true) }

    /// Default user download directory (`~/Downloads`).
    public static var defaultDownloadsDirectory: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
    }

    /// Creates all application directories with owner-only permissions (0700).
    public func createDirectories() throws {
        let fm = FileManager.default
        for dir in [root, backupsDirectory, torrentsDirectory, logsDirectory, ipcDirectory, temporaryDirectory,
                    toolsDirectory, toolsRuntimeDirectory] {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            } catch {
                throw NexusError.fileSystem("Cannot create \(dir.path): \(error.localizedDescription)")
            }
        }
    }
}
