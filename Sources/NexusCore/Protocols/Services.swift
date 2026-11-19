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
    public init(url: URL, kind: MediaKind, mimeType: String? = nil, pageURL: URL? = nil,
                pageTitle: String? = nil, sizeBytes: Int64? = nil, detectedAt: Date = Date()) {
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

    public init(id: String, kind: MediaKind, url: URL, representationID: String? = nil, audioURL: URL? = nil,
                audioRepresentationID: String? = nil, width: Int? = nil, height: Int? = nil, bandwidth: Int? = nil,
                codecs: String? = nil, durationSeconds: Double? = nil, estimatedSizeBytes: Int64? = nil,
                outputExtension: String, label: String) {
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
