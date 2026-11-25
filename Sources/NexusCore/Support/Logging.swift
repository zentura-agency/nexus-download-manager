import Foundation
import os

/// Central os.Logger instances. Never log credentials, cookies, or full URLs with
/// query strings at `.public` privacy — use `privacy: .private` for user data.
public enum NexusLog {
    public static let subsystem = AppPaths.bundleIdentifier
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let download = Logger(subsystem: subsystem, category: "download")
    public static let network = Logger(subsystem: subsystem, category: "network")
    public static let torrent = Logger(subsystem: subsystem, category: "torrent")
    public static let database = Logger(subsystem: subsystem, category: "database")
    public static let browser = Logger(subsystem: subsystem, category: "browser")
    public static let media = Logger(subsystem: subsystem, category: "media")
    /// Site video engine (yt-dlp child processes, tool installs). Never log argv, URLs or cookies here.
    public static let siteMedia = Logger(subsystem: subsystem, category: "site-media")
    public static let filesystem = Logger(subsystem: subsystem, category: "filesystem")
    public static let scheduler = Logger(subsystem: subsystem, category: "scheduler")
    public static let ui = Logger(subsystem: subsystem, category: "ui")
}
