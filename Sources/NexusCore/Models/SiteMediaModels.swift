import Foundation

/// Video sites served by the site engine (yt-dlp run as a separate process).
public enum SiteKind: String, Codable, Sendable, CaseIterable, Hashable {
    case youtube, dailymotion, facebook, instagram, x

    public var displayName: String {
        switch self {
        case .youtube: return "YouTube"
        case .dailymotion: return "Dailymotion"
        case .facebook: return "Facebook"
        case .instagram: return "Instagram"
        case .x: return "X"
        }
    }

    /// Cookie domains (leading dot) for the user's session on this site. X pages may come from
    /// twitter.com, so both domains are listed.
    public var cookieDomains: [String] {
        switch self {
        case .youtube: return [".youtube.com"]
        case .dailymotion: return [".dailymotion.com"]
        case .facebook: return [".facebook.com"]
        case .instagram: return [".instagram.com"]
        case .x: return [".x.com", ".twitter.com"]
        }
    }
}

/// How the separately downloaded video and audio of a site selection are combined.
public enum SiteMuxMode: String, Codable, Sendable, Hashable {
    /// yt-dlp merges with ffmpeg (`v+a --merge-output-format …`).
    case ffmpeg
    /// yt-dlp saves the two tracks separately (`v,a`); Nexus combines them with AVFoundation.
    case avfoundation
    /// One file, nothing to combine.
    case none
}

/// Classified site engine failure (see `StderrClassifier`).
public enum SiteFailureKind: String, Codable, Sendable, Hashable, CaseIterable {
    case siteChanged, botCheck, loginRequired, noAccess, drm, geo, unsupported, forbidden, rateLimited
    case needsFFmpeg, needsJSRuntime, noFormats, live, network, internalError, engineMissing
    case outputRejected, unknown
    /// Removed, deleted, private-and-hidden or never existed ("Video unavailable", "Not found").
    case unavailable
}

/// One choice in the site quality picker.
public struct SiteFormatRow: Codable, Sendable, Hashable, Identifiable {
    public enum Mode: String, Codable, Sendable, Hashable { case video, audio }

    public var id: String
    public var mode: Mode
    /// "1080p", "M4A (AAC ~128k)", …
    public var label: String
    /// Container and codec badge, e.g. "MP4 · H.264".
    public var detail: String
    public var height: Int?
    public var sizeBytes: Int64?
    /// False for rows shown greyed out (for example "needs ffmpeg").
    public var isAvailable: Bool
    public var unavailableReason: String?
    /// The selection to store in `NewDownloadRequest.mediaVariantJSON` (kind `.sitePage`).
    public var variant: MediaVariant

    public init(id: String, mode: Mode, label: String, detail: String, height: Int? = nil, sizeBytes: Int64? = nil,
                isAvailable: Bool = true, unavailableReason: String? = nil, variant: MediaVariant) {
        self.id = id
        self.mode = mode
        self.label = label
        self.detail = detail
        self.height = height
        self.sizeBytes = sizeBytes
        self.isAvailable = isAvailable
        self.unavailableReason = unavailableReason
        self.variant = variant
    }
}

/// What the site engine found on a page.
public struct SiteMediaInfo: Sendable, Hashable {
    public var site: SiteKind
    /// Canonical page URL (what downloads are made from).
    public var pageURL: URL
    public var title: String
    public var extractorKey: String?
    public var durationSeconds: Double?
    public var thumbnailURL: URL?
    public var uploader: String?
    /// Live or upcoming streams are not downloaded.
    public var isLive: Bool
    /// Every format was DRM-protected.
    public var isProtected: Bool
    /// Further items of a multi-item post (carousel) that are not offered yet.
    public var additionalItemCount: Int
    public var videoRows: [SiteFormatRow]
    public var audioRows: [SiteFormatRow]
    /// Short info lines for the picker (e.g. "Some qualities may be missing (YouTube restriction).").
    public var notices: [String]
    public var engineVersion: String?

    public init(site: SiteKind, pageURL: URL, title: String, extractorKey: String? = nil, durationSeconds: Double? = nil,
                thumbnailURL: URL? = nil, uploader: String? = nil, isLive: Bool = false, isProtected: Bool = false,
                additionalItemCount: Int = 0, videoRows: [SiteFormatRow] = [], audioRows: [SiteFormatRow] = [],
                notices: [String] = [], engineVersion: String? = nil) {
        self.site = site
        self.pageURL = pageURL
        self.title = title
        self.extractorKey = extractorKey
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
        self.uploader = uploader
        self.isLive = isLive
        self.isProtected = isProtected
        self.additionalItemCount = additionalItemCount
        self.videoRows = videoRows
        self.audioRows = audioRows
        self.notices = notices
        self.engineVersion = engineVersion
    }
}

/// A separately downloaded program used for site videos.
public enum SiteTool: String, Codable, Sendable, CaseIterable, Hashable {
    case ytDlp = "yt-dlp"
    case deno
    case ffmpeg

    public var displayName: String {
        switch self {
        case .ytDlp: return "yt-dlp"
        case .deno: return "Deno"
        case .ffmpeg: return "ffmpeg"
        }
    }
}

/// Installation state of one site tool.
public struct SiteToolStatus: Sendable, Hashable {
    public var tool: SiteTool
    public var isInstalled: Bool
    public var version: String?
    public var channel: SiteEngineChannel?
    public var installedAt: Date?
    /// "Nexus", "Homebrew", "Custom path", …
    public var source: String?
    /// Plain description of a problem (for example a failed integrity check).
    public var problem: String?

    public init(tool: SiteTool, isInstalled: Bool, version: String? = nil, channel: SiteEngineChannel? = nil,
                installedAt: Date? = nil, source: String? = nil, problem: String? = nil) {
        self.tool = tool
        self.isInstalled = isInstalled
        self.version = version
        self.channel = channel
        self.installedAt = installedAt
        self.source = source
        self.problem = problem
    }
}

/// Installation state of all site tools.
public struct SiteToolsStatus: Sendable, Hashable {
    public var tools: [SiteToolStatus]

    public init(tools: [SiteToolStatus]) {
        self.tools = tools
    }

    public subscript(tool: SiteTool) -> SiteToolStatus {
        tools.first { $0.tool == tool } ?? SiteToolStatus(tool: tool, isInstalled: false)
    }

    /// yt-dlp is installed (site videos can be downloaded).
    public var isReady: Bool { self[.ytDlp].isInstalled }
    public var hasFFmpeg: Bool { self[.ffmpeg].isInstalled }
    public var hasJSRuntime: Bool { self[.deno].isInstalled }
}
