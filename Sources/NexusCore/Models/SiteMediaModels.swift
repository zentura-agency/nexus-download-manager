import Foundation

/// Video sites served by the site engine (yt-dlp run as a separate process).
public enum SiteKind: String, Codable, Sendable, CaseIterable, Hashable {
    case youtube, dailymotion, facebook, instagram, x, linkedin
    /// A page on any other site, read by the site engine's own extractors or its generic player
    /// detection (an explicit user action only). Never sent a browser session.
    case web

    public var displayName: String {
        switch self {
        case .youtube: return "YouTube"
        case .dailymotion: return "Dailymotion"
        case .facebook: return "Facebook"
        case .instagram: return "Instagram"
        case .x: return "X"
        case .linkedin: return "LinkedIn"
        case .web: return "Web"
        }
    }

    /// Cookie domains (leading dot) for the user's session on this site. X pages may come from
    /// twitter.com, so both domains are listed. Other sites (`.web`) never get a session.
    public var cookieDomains: [String] {
        switch self {
        case .youtube: return [".youtube.com"]
        case .dailymotion: return [".dailymotion.com"]
        case .facebook: return [".facebook.com"]
        case .instagram: return [".instagram.com"]
        case .x: return [".x.com", ".twitter.com"]
        case .linkedin: return [".linkedin.com"]
        case .web: return []
        }
    }

    /// The sites Nexus knows by name (everything except `.web`).
    public static var named: [SiteKind] { allCases.filter { $0 != .web } }
}

/// A playlist, channel or album page on a site the engine reads.
public struct SitePlaylistMatch: Sendable, Hashable {
    public let site: SiteKind
    public let canonicalURL: URL
    public let playlistID: String

    public init(site: SiteKind, canonicalURL: URL, playlistID: String) {
        self.site = site
        self.canonicalURL = canonicalURL
        self.playlistID = playlistID
    }
}

/// One video of a playlist, as listed by the site engine (not resolved yet).
public struct SitePlaylistEntry: Sendable, Hashable, Identifiable {
    /// 1-based position in the playlist, counted the way the site engine counts (a place it lists
    /// as empty counts too).
    public var index: Int
    /// The page the download is made from: the video's own page, or for a video without one, the
    /// page it is on (see `pagePosition`).
    public var url: URL
    public var title: String
    public var durationSeconds: Double?
    /// Set when the entry has no page of its own (several videos on one page that all carry the
    /// page's address): its position on the page, which the engine downloads with --playlist-items.
    public var pagePosition: Int?
    /// For a video downloaded by its position: the plain link to its file that the listing showed,
    /// when no other video of the page has the same one. It only names the download
    /// (`itemAddress`); the video itself is fetched from the page when the download starts, so the
    /// quality choice applies and a link that has expired by then doesn't matter.
    public var directURL: URL?
    public var id: String { "\(index)|\(url.absoluteString)" }

    public init(index: Int, url: URL, title: String, durationSeconds: Double? = nil, pagePosition: Int? = nil,
                directURL: URL? = nil) {
        self.index = index
        self.url = url
        self.title = title
        self.durationSeconds = durationSeconds
        self.pagePosition = pagePosition
        self.directURL = directURL
    }

    /// The address the download is saved under, by which a second copy is found: the video's own
    /// page; for a video downloaded by its position, its file's link (`directURL`), else the page
    /// with "#item-N" (the engine drops the fragment and uses the position). So each video of a
    /// page is a download of its own, and adding the same one again is still caught.
    public var itemAddress: URL {
        guard let position = pagePosition else { return url }
        if let directURL { return directURL }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.fragment = "item-\(position)"
        return parts.url ?? url
    }
}

/// A playlist read by the site engine.
public struct SitePlaylistInfo: Sendable, Hashable {
    public var site: SiteKind
    public var pageURL: URL
    public var title: String
    public var uploader: String?
    public var entries: [SitePlaylistEntry]
    /// Items the site reports in total (may be more than listed).
    public var totalCount: Int?
    /// Items left out (unavailable or not a page Nexus can download from).
    public var skippedCount: Int

    public init(site: SiteKind, pageURL: URL, title: String, uploader: String? = nil, entries: [SitePlaylistEntry],
                totalCount: Int? = nil, skippedCount: Int = 0) {
        self.site = site
        self.pageURL = pageURL
        self.title = title
        self.uploader = uploader
        self.entries = entries
        self.totalCount = totalCount
        self.skippedCount = skippedCount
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
    /// The post exists but has no video (a text or photo post on X, Instagram or Facebook).
    case noVideo
}

/// Choices made in the New Download form (⌘N) that carry over to a site video download, chosen
/// afterwards in the quality picker. Runtime only (part of a ``MediaCandidate``, never persisted).
public struct SiteDownloadOptions: Sendable, Hashable {
    /// Folder the user picked; nil = automatic (by category).
    public var destinationDirectory: String?
    /// Category the user picked; nil = Videos or Music, by the chosen quality.
    public var categoryID: Int64?
    /// nil = default queue.
    public var queueID: Int64?
    public var priority: DownloadPriority
    /// Bytes per second; nil = unlimited.
    public var speedLimit: Int64?
    /// False adds the download without starting it ("Add" instead of "Download").
    public var startImmediately: Bool

    public init(destinationDirectory: String? = nil, categoryID: Int64? = nil, queueID: Int64? = nil,
                priority: DownloadPriority = .normal, speedLimit: Int64? = nil, startImmediately: Bool = true) {
        self.destinationDirectory = destinationDirectory
        self.categoryID = categoryID
        self.queueID = queueID
        self.priority = priority
        self.speedLimit = speedLimit
        self.startImmediately = startImmediately
    }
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
    /// The page holds several videos (a playlist, an album, a page with many players), or one the
    /// engine can only fetch by its position on the page: they are listed here and the picker
    /// offers to choose among them.
    public var playlist: SitePlaylistInfo?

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
    /// The tools Nexus itself installs under the current settings: yt-dlp always; Deno unless
    /// another JavaScript runtime (or none) is chosen; ffmpeg unless Homebrew's (or none) is chosen.
    public var managed: Set<SiteTool>

    public init(tools: [SiteToolStatus], managed: Set<SiteTool> = Set(SiteTool.allCases)) {
        self.tools = tools
        self.managed = managed
    }

    public subscript(tool: SiteTool) -> SiteToolStatus {
        tools.first { $0.tool == tool } ?? SiteToolStatus(tool: tool, isInstalled: false)
    }

    /// yt-dlp is installed (site videos can be downloaded).
    public var isReady: Bool { self[.ytDlp].isInstalled }
    /// Tools Nexus should install that are missing, for example after an install that stopped
    /// after yt-dlp (closed pop-up, rate limit, failed download).
    public var missing: [SiteTool] { SiteTool.allCases.filter { managed.contains($0) && !self[$0].isInstalled } }
    /// Every tool the settings call for is installed: the picker can read pages at full quality.
    public var isComplete: Bool { isReady && missing.isEmpty }
    public var hasFFmpeg: Bool { self[.ffmpeg].isInstalled }
    public var hasJSRuntime: Bool { self[.deno].isInstalled }
}
