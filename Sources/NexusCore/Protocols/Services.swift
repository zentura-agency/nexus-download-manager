import Foundation

// MARK: - HTTP fetching (used by media handlers; implemented by NexusNetworking.HTTPClient)

public protocol HTTPFetching: Sendable {
    /// GET returning the body (bounded by `maxBytes`) and the final response.
    func fetchData(_ url: URL, headers: [HTTPHeader], maxBytes: Int) async throws -> (Data, HTTPURLResponse)
    /// GET streaming the body to `destination` (overwritten). `progress` receives cumulative bytes.
    func download(_ url: URL, headers: [HTTPHeader], to destination: URL,
                  progress: (@Sendable (Int64) -> Void)?) async throws -> HTTPURLResponse
}

// MARK: - Media

public enum MediaKind: String, Codable, Sendable, Hashable, CaseIterable {
    case directVideo, directAudio, hls, dash
    /// A page on a supported video site (see ``SitePageClassifier``); resolved by ``SiteMediaResolving``.
    case sitePage
}

/// A media resource detected by the browser extension or by URL inspection.
public struct MediaCandidate: Codable, Sendable, Hashable, Identifiable {
    public var url: URL
    public var kind: MediaKind
    public var mimeType: String?
    public var pageURL: URL?
    public var pageTitle: String?
    public var sizeBytes: Int64?
    public var detectedAt: Date
    /// Site pages only: the user's own browser session (Cookie header) for that site, sent by the
    /// extension when the user allowed cookies. Runtime only: never encoded or persisted.
    public var cookieHeader: String?
    /// Site pages only: the browser's exact User-Agent (sent together with the cookies). Runtime only.
    public var userAgent: String?
    /// Site pages opened from the New Download form: the folder, category, queue, priority,
    /// speed limit and "Start now" chosen there. Runtime only.
    public var siteOptions: SiteDownloadOptions?

    private enum CodingKeys: String, CodingKey {
        case url, kind, mimeType, pageURL, pageTitle, sizeBytes, detectedAt
    }

    public init(url: URL, kind: MediaKind, mimeType: String? = nil, pageURL: URL? = nil,
                pageTitle: String? = nil, sizeBytes: Int64? = nil, detectedAt: Date = Date(),
                cookieHeader: String? = nil, userAgent: String? = nil, siteOptions: SiteDownloadOptions? = nil) {
        self.cookieHeader = cookieHeader
        self.userAgent = userAgent
        self.siteOptions = siteOptions
        self.url = url
        self.kind = kind
        self.mimeType = mimeType
        self.pageURL = pageURL
        self.pageTitle = pageTitle
        self.sizeBytes = sizeBytes
        self.detectedAt = detectedAt
    }
    public var id: String { url.absoluteString }
}

/// A downloadable rendition of a media resource.
public struct MediaVariant: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: MediaKind
    /// Direct file URL, HLS media playlist URL, or DASH MPD URL.
    public var url: URL
    /// DASH: representation id of the video track; HLS: nil.
    public var representationID: String?
    /// Separate audio rendition (HLS EXT-X-MEDIA / DASH audio AdaptationSet).
    public var audioURL: URL?
    public var audioRepresentationID: String?
    public var width: Int?
    public var height: Int?
    public var bandwidth: Int?
    public var codecs: String?
    public var durationSeconds: Double?
    public var estimatedSizeBytes: Int64?
    /// Suggested output extension (mp4, ts, m4a, webm…).
    public var outputExtension: String
    public var label: String

    // MARK: Site video selections (kind `.sitePage`; nil for every other kind, so old rows decode as before)

    /// Canonical page URL the site engine downloads from.
    public var pageURL: URL?
    /// yt-dlp extractor key (e.g. "Youtube"), informational.
    public var extractorKey: String?
    /// Complete `-f` selector: exact format IDs first, then the semantic fallback.
    public var formatSelector: String?
    /// The semantic part of ``formatSelector`` (used when exact IDs disappear between runs).
    public var fallbackSelector: String?
    public var videoFormatID: String?
    public var audioFormatID: String?
    /// How video and audio are combined.
    public var mux: SiteMuxMode?
    public var audioOnly: Bool?
    /// `mp3`, `opus` or `m4a` when audio is converted by ffmpeg (`-x --audio-format`).
    public var audioConvert: String?
    /// `mp4`, `mkv` or `webm` for `--merge-output-format`.
    public var mergeFormat: String?
    /// Site engine version that produced the selection.
    public var engineVersion: String?
    /// 1-based item of a multi-item post (carousel); nil for single videos.
    public var playlistIndex: Int?
    /// `mp4` or `mkv` for `--remux-video` (playlist items: one container whatever the site serves).
    public var remuxVideo: String?
    /// yt-dlp format sort (`-S`), e.g. `res:1080,vcodec:h264,acodec:aac` (playlist items, whose
    /// formats aren't read in advance). `res` is the smaller side, so portrait videos count right.
    public var formatSort: String?

    public init(id: String, kind: MediaKind, url: URL, representationID: String? = nil, audioURL: URL? = nil,
                audioRepresentationID: String? = nil, width: Int? = nil, height: Int? = nil, bandwidth: Int? = nil,
                codecs: String? = nil, durationSeconds: Double? = nil, estimatedSizeBytes: Int64? = nil,
                outputExtension: String, label: String,
                pageURL: URL? = nil, extractorKey: String? = nil, formatSelector: String? = nil,
                fallbackSelector: String? = nil, videoFormatID: String? = nil, audioFormatID: String? = nil,
                mux: SiteMuxMode? = nil, audioOnly: Bool? = nil, audioConvert: String? = nil,
                mergeFormat: String? = nil, engineVersion: String? = nil, playlistIndex: Int? = nil,
                remuxVideo: String? = nil, formatSort: String? = nil) {
        self.id = id
        self.kind = kind
        self.url = url
        self.representationID = representationID
        self.audioURL = audioURL
        self.audioRepresentationID = audioRepresentationID
        self.width = width
        self.height = height
        self.bandwidth = bandwidth
        self.codecs = codecs
        self.durationSeconds = durationSeconds
        self.estimatedSizeBytes = estimatedSizeBytes
        self.outputExtension = outputExtension
        self.label = label
        self.pageURL = pageURL
        self.extractorKey = extractorKey
        self.formatSelector = formatSelector
        self.fallbackSelector = fallbackSelector
        self.videoFormatID = videoFormatID
        self.audioFormatID = audioFormatID
        self.mux = mux
        self.audioOnly = audioOnly
        self.audioConvert = audioConvert
        self.mergeFormat = mergeFormat
        self.engineVersion = engineVersion
        self.playlistIndex = playlistIndex
        self.remuxVideo = remuxVideo
        self.formatSort = formatSort
    }

    public var resolutionLabel: String? {
        guard let h = height else { return nil }
        return "\(h)p"
    }
}

/// Inspects media URLs (direct files, HLS, DASH). Throws ``NexusError/protectedContent(_:)``
/// for DRM/encrypted streams — protected media is never downloaded.
public protocol MediaInspecting: Sendable {
    func classify(url: URL, mimeType: String?) -> MediaKind?
    func inspect(url: URL, headers: [HTTPHeader]) async throws -> [MediaVariant]
}

/// Downloads segmented media for `.hls`/`.dash` downloads on behalf of the download engine.
public protocol MediaDownloadHandling: Sendable {
    func canHandle(_ kind: DownloadKind) -> Bool
    /// Downloads the variant encoded in `item.mediaVariantJSON` into `outputURL`.
    /// `workingDirectory` is a private temp directory owned by the caller (deleted afterwards).
    /// `progress(done, total?)` reports bytes. Must honor task cancellation.
    func download(item: DownloadItem, headers: [HTTPHeader], workingDirectory: URL, outputURL: URL,
                  progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws
}

/// A media handler that also receives the download's cookies (site downloads need the user's
/// browser session for some videos). The engine calls this variant when the handler conforms.
/// Cookies are a raw `Cookie` header value from the Keychain; they must never be logged or put
/// in a child process's argv.
public protocol SiteMediaDownloadHandling: MediaDownloadHandling {
    func download(item: DownloadItem, headers: [HTTPHeader], cookies: String?, workingDirectory: URL,
                  outputURL: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws
}

// MARK: - Site video (YouTube, Dailymotion, Facebook, Instagram, X)

/// Reads the available qualities of a supported site page through the site engine.
public protocol SiteMediaResolving: Sendable {
    /// - Parameters:
    ///   - pageURL: a URL accepted by ``SitePageClassifier`` (rejected otherwise).
    ///   - cookieHeader: the user's own session for that site, only when they opted in.
    ///   - userAgent: the browser's exact User-Agent (sent with cookies so session and UA match).
    /// - Throws: ``NexusError/protectedContent(_:)`` for DRM, ``NexusError/siteMedia(_:_:)`` otherwise.
    func resolve(pageURL: URL, cookieHeader: String?, userAgent: String?) async throws -> SiteMediaInfo
    /// Lists the videos of a playlist, channel or album page (titles and pages, not formats).
    func resolvePlaylist(pageURL: URL) async throws -> SitePlaylistInfo
}

public extension SiteMediaResolving {
    func resolvePlaylist(pageURL: URL) async throws -> SitePlaylistInfo {
        throw NexusError.siteMedia(.unsupported, "Playlists aren't available.")
    }
}

/// Installs, updates and reports the separately downloaded site tools (yt-dlp, Deno, ffmpeg).
public protocol SiteToolStatusProviding: Sendable {
    func toolsStatus() async -> SiteToolsStatus
    /// Downloads and verifies the given tools (already installed and current tools are skipped).
    func install(_ tools: Set<SiteTool>) async throws
    /// Updates installed tools; returns true when anything changed.
    func checkForUpdates() async throws -> Bool
    /// Switches a tool back to the previous installed version.
    func rollback(_ tool: SiteTool) async throws
    /// Deletes a tool's installed versions.
    func remove(_ tool: SiteTool) async throws
}

// MARK: - Files

public protocol FileHashing: Sendable {
    /// Lowercase hex SHA-256 of a file, streaming (constant memory). `progress` gets bytes hashed.
    func sha256(of url: URL, progress: (@Sendable (Int64) -> Void)?) async throws -> String
}

public protocol ArchiveExtracting: Sendable {
    /// Extracts a ZIP archive into `directory` with path-traversal, symlink and size protections.
    /// Returns extracted file URLs.
    func extractZip(_ archive: URL, to directory: URL) async throws -> [URL]
}

// MARK: - Browser integration

public protocol BrowserIntegrationControlling: Sendable {
    func states() async -> [BrowserIntegrationState]
    /// Writes the native messaging host manifest for Chrome/Firefox (Safari uses the app extension).
    func installHost(for browser: BrowserKind) async throws
    func uninstallHost(for browser: BrowserKind) async throws
    func setEnabled(_ browser: BrowserKind, enabled: Bool) async throws
    /// Bundled unpacked extension directory for "Load unpacked"/"Load Temporary Add-on".
    func extensionDirectory(for browser: BrowserKind) -> URL?
    /// Whether the local IPC listener is accepting connections.
    func isListening() async -> Bool
    /// Media candidates reported by browser extensions (most recent first).
    func detectedMedia() async -> [MediaCandidate]
    func mediaEvents() -> AsyncStream<[MediaCandidate]>
    func clearDetectedMedia() async
    /// Every supported browser with installation and host-registration status.
    func detectedBrowsers() async -> [DetectedBrowser]
    /// One-click setup: registers the native host for that browser and opens its extensions page
    /// (Safari: opens Safari's extension settings).
    func setUpBrowser(id: String) async throws
}

extension BrowserIntegrationControlling {
    public func detectedBrowsers() async -> [DetectedBrowser] { [] }
    public func setUpBrowser(id: String) async throws {
        throw NexusError.unsupported("browser setup is not available")
    }
}

// MARK: - Updates

public protocol UpdateChecking: Sendable {
    /// False when no update feed is configured (fully functional without update server).
    var isAvailable: Bool { get }
    func checkForUpdates() async
    func setAutomaticChecks(_ enabled: Bool) async
}

/// No-op updater used when Sparkle/feed is not configured.
public struct DisabledUpdater: UpdateChecking {
    public init() {}
    public var isAvailable: Bool { false }
    public func checkForUpdates() async {}
    public func setAutomaticChecks(_ enabled: Bool) async {}
}
