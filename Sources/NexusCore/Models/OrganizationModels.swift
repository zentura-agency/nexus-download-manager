import Foundation

/// A download category (Programs, Videos, …). Built-in categories cannot be deleted.
public struct DownloadCategory: Codable, Sendable, Identifiable, Hashable {
    public var id: Int64
    public var name: String
    /// SF Symbol name.
    public var symbolName: String
    /// Lowercased extensions without dot.
    public var fileExtensions: [String]
    /// Optional custom directory; nil = default download directory + "/" + name.
    public var directory: String?
    public var isBuiltIn: Bool
    public var sortOrder: Int

    public init(id: Int64, name: String, symbolName: String, fileExtensions: [String],
                directory: String? = nil, isBuiltIn: Bool, sortOrder: Int) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.fileExtensions = fileExtensions
        self.directory = directory
        self.isBuiltIn = isBuiltIn
        self.sortOrder = sortOrder
    }
}

/// A download queue. Exactly one queue is the default ("Main Queue").
public struct DownloadQueueInfo: Codable, Sendable, Identifiable, Hashable {
    public var id: Int64
    public var name: String
    /// Maximum simultaneous downloads in this queue.
    public var maxConcurrent: Int
    public var isDefault: Bool
    /// Whether the queue is allowed to start downloads (stopped queues hold items in `.queued`).
    public var isRunning: Bool
    public var sortOrder: Int
    public var createdAt: Date

    public init(id: Int64, name: String, maxConcurrent: Int, isDefault: Bool, isRunning: Bool = true,
                sortOrder: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.maxConcurrent = maxConcurrent
        self.isDefault = isDefault
        self.isRunning = isRunning
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

/// Action performed after a schedule's queue finishes.
public enum PostCompletionAction: String, Codable, Sendable, CaseIterable, Hashable {
    case none
    case quitApplication
    case sleep
    case shutdown

    public var displayName: String {
        switch self {
        case .none: return "Do nothing"
        case .quitApplication: return "Quit Nexus"
        case .sleep: return "Sleep Mac"
        case .shutdown: return "Shut down Mac"
        }
    }
}

/// A start/stop schedule for a queue, optionally with a bandwidth limit while active.
public struct DownloadSchedule: Codable, Sendable, Identifiable, Hashable {
    public var id: Int64
    public var name: String
    /// nil = applies to the default queue.
    public var queueID: Int64?
    public var isEnabled: Bool
    /// Minutes after local midnight to start (0…1439).
    public var startMinute: Int
    /// Minutes after local midnight to stop, nil = no stop time.
    public var stopMinute: Int?
    /// Bitmask of weekdays, bit 0 = Sunday … bit 6 = Saturday. 0 = one-shot on `oneShotDate`.
    public var weekdayMask: Int
    /// For one-shot schedules: the date (local) to run.
    public var oneShotDate: Date?
    public var postCompletionAction: PostCompletionAction
    /// Global download limit (bytes/s) while the schedule window is active; nil = unchanged.
    public var bandwidthLimit: Int64?
    public var lastRunAt: Date?

    public init(id: Int64, name: String, queueID: Int64? = nil, isEnabled: Bool = true, startMinute: Int,
                stopMinute: Int? = nil, weekdayMask: Int = 0b111_1111, oneShotDate: Date? = nil,
                postCompletionAction: PostCompletionAction = .none, bandwidthLimit: Int64? = nil,
                lastRunAt: Date? = nil) {
        self.id = id
        self.name = name
        self.queueID = queueID
        self.isEnabled = isEnabled
        self.startMinute = startMinute
        self.stopMinute = stopMinute
        self.weekdayMask = weekdayMask
        self.oneShotDate = oneShotDate
        self.postCompletionAction = postCompletionAction
        self.bandwidthLimit = bandwidthLimit
        self.lastRunAt = lastRunAt
    }

    public func runsOn(weekday: Int) -> Bool { // weekday: 1 = Sunday (Calendar convention)
        weekdayMask & (1 << (weekday - 1)) != 0
    }
}

/// Kind of history entry.
public enum HistoryEventKind: String, Codable, Sendable, CaseIterable, Hashable {
    case added, started, paused, resumed, completed, failed, cancelled, removed, verified, moved, extracted
}

/// Persistent activity log entry (survives deletion of the download record).
public struct HistoryEntry: Codable, Sendable, Identifiable, Hashable {
    public var id: Int64
    public var downloadID: UUID?
    public var torrentID: UUID?
    public var kind: HistoryEventKind
    public var title: String
    public var detail: String?
    public var bytes: Int64?
    public var createdAt: Date

    public init(id: Int64 = 0, downloadID: UUID? = nil, torrentID: UUID? = nil, kind: HistoryEventKind,
                title: String, detail: String? = nil, bytes: Int64? = nil, createdAt: Date = Date()) {
        self.id = id
        self.downloadID = downloadID
        self.torrentID = torrentID
        self.kind = kind
        self.title = title
        self.detail = detail
        self.bytes = bytes
        self.createdAt = createdAt
    }
}

/// Supported browsers for integration.
public enum BrowserKind: String, Codable, Sendable, CaseIterable, Hashable {
    case chrome, firefox, safari
    public var displayName: String {
        switch self {
        case .chrome: return "Google Chrome"
        case .firefox: return "Mozilla Firefox"
        case .safari: return "Safari"
        }
    }
}

/// Persistent browser integration state.
public struct BrowserIntegrationState: Codable, Sendable, Hashable, Identifiable {
    public var browser: BrowserKind
    public var isEnabled: Bool
    /// Native messaging host manifest installed for this browser.
    public var isHostInstalled: Bool
    public var extensionVersion: String?
    public var lastSeenAt: Date?

    public init(browser: BrowserKind, isEnabled: Bool = true, isHostInstalled: Bool = false,
                extensionVersion: String? = nil, lastSeenAt: Date? = nil) {
        self.browser = browser
        self.isEnabled = isEnabled
        self.isHostInstalled = isHostInstalled
        self.extensionVersion = extensionVersion
        self.lastSeenAt = lastSeenAt
    }

    public var id: String { browser.rawValue }
}

/// Engine family of a browser (decides which extension and host manifest it uses).
public enum BrowserFamily: String, Codable, Sendable, CaseIterable, Hashable {
    /// Chrome, Edge, Brave, Arc, Vivaldi, Opera, Chromium… (Chrome extension + Chromium host manifest).
    case chromium
    /// Firefox and its forks (Firefox extension + Mozilla host manifest).
    case firefox
    /// Safari (bundled Safari Web Extension, no host manifest).
    case safari

    /// The extension build / integration record this family uses.
    public var integrationKind: BrowserKind {
        switch self {
        case .chromium: return .chrome
        case .firefox: return .firefox
        case .safari: return .safari
        }
    }
}

/// A browser found on this Mac and its integration status.
public struct DetectedBrowser: Codable, Sendable, Hashable, Identifiable {
    /// Bundle identifier (e.g. `com.google.Chrome`).
    public var id: String
    public var name: String
    public var family: BrowserFamily
    /// Location of the application bundle, when installed.
    public var appPath: String?
    /// The native messaging host is registered for this browser.
    public var isHostInstalled: Bool
    /// The browser's extensions page (e.g. `chrome://extensions`), where the extension is loaded.
    public var extensionsPageURL: String?

    public init(id: String, name: String, family: BrowserFamily, appPath: String?, isHostInstalled: Bool,
                extensionsPageURL: String?) {
        self.id = id
        self.name = name
        self.family = family
        self.appPath = appPath
        self.isHostInstalled = isHostInstalled
        self.extensionsPageURL = extensionsPageURL
    }

    public var isInstalled: Bool { appPath != nil }
}
