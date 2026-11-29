import Foundation

public enum AppTheme: String, Codable, Sendable, CaseIterable, Hashable {
    case system, light, dark
    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum ProxyKind: String, Codable, Sendable, CaseIterable, Hashable {
    case none, system, http, https, socks5
}

/// Proxy configuration. The password (if any) is stored in Keychain under account "proxy".
public struct ProxySettings: Codable, Sendable, Hashable {
    public var kind: ProxyKind = .system
    public var host: String = ""
    public var port: Int = 0
    public var username: String = ""
    public var hasPassword: Bool = false
    /// Apply the proxy to BitTorrent peer/tracker connections as well.
    public var applyToTorrents: Bool = false
    public init() {}
}

public enum TorrentEncryptionMode: String, Codable, Sendable, CaseIterable, Hashable {
    /// Prefer encrypted connections, accept plaintext.
    case enabled
    /// Require encrypted connections.
    case forced
    /// Disable protocol encryption.
    case disabled
}

public struct GeneralSettings: Codable, Sendable, Hashable {
    public var theme: AppTheme = .system
    /// Default directory for downloads; empty = ~/Downloads.
    public var defaultDownloadDirectory: String = ""
    public var organizeByCategory: Bool = true
    public var fileConflictPolicy: FileConflictPolicy = .rename
    public var showNotifications: Bool = true
    /// Keep the app alive in the menu bar when the main window is closed.
    public var keepRunningInMenuBar: Bool = true
    public var launchAtLogin: Bool = false
    /// Resume interrupted downloads automatically after relaunch.
    public var autoResumeOnLaunch: Bool = true
    public var confirmBeforeDeletingFiles: Bool = true
    public var monitorClipboard: Bool = false
    public init() {}
}

public struct DownloadSettings: Codable, Sendable, Hashable {
    /// Connections per download (1…32). Default 8.
    public var connectionsPerDownload: Int = 8
    /// Simultaneous active downloads across queues (global cap).
    public var maxConcurrentDownloads: Int = 4
    /// Minimum segment size before splitting (bytes).
    public var minimumSegmentSize: Int64 = 1 << 20
    /// Global download limit in bytes/s; 0 = unlimited.
    public var globalSpeedLimit: Int64 = 0
    public var maxRetries: Int = 5
    public var retryBaseDelaySeconds: Double = 2
    public var connectionTimeoutSeconds: Double = 30
    /// Adapt connection count to measured throughput.
    public var adaptiveConnections: Bool = true
    /// Compute SHA-256 of every completed download.
    public var computeSHA256OnCompletion: Bool = true
    public var userAgent: String = "NexusDownloadManager/1.0"
    /// Prevent idle system sleep while downloads are running (the display may still sleep) (B26).
    public var keepAwakeWhileDownloading: Bool = true
    /// Allow redirects from https to http.
    public var allowInsecureRedirects: Bool = false
    /// Warn and ask before adding a URL that already exists.
    public var detectDuplicates: Bool = true
    public var proxy: ProxySettings = ProxySettings()
    public init() {}
}

public struct TorrentSettings: Codable, Sendable, Hashable {
    /// 0 = pick a random port at first launch.
    public var listenPort: Int = 0
    public var enableDHT: Bool = true
    public var enablePEX: Bool = true
    public var enableLSD: Bool = true
    public var enableUPnP: Bool = false
    public var enableNATPMP: Bool = false
    public var encryption: TorrentEncryptionMode = .enabled
    /// bytes/s, 0 = unlimited
    public var globalDownloadLimit: Int64 = 0
    /// bytes/s, 0 = unlimited. Conservative default so seeding does not saturate uplinks.
    public var globalUploadLimit: Int64 = 1_048_576
    public var maxConnections: Int = 300
    public var maxConnectionsPerTorrent: Int = 80
    public var maxUploadSlotsPerTorrent: Int = 8
    public var maxActiveDownloads: Int = 3
    public var maxActiveSeeds: Int = 3
    public var maxActiveTorrents: Int = 6
    /// Default seeding stop ratio; nil = no ratio limit.
    public var seedRatioLimit: Double? = 1.0
    /// Default seeding time limit in minutes; nil = no time limit.
    public var seedTimeLimitMinutes: Int? = 24 * 60
    /// Seed indefinitely (overrides ratio/time limits).
    public var seedIndefinitely: Bool = false
    /// Default save path for torrents; empty = default download directory.
    public var defaultSavePath: String = ""
    public var preallocateFiles: Bool = false
    public var anonymousMode: Bool = false
    /// Show magnet file selection before downloading.
    public var askForFileSelection: Bool = true
    public init() {}
}

public struct BrowserSettings: Codable, Sendable, Hashable {
    public var captureEnabled: Bool = true
    /// Only take over downloads with these extensions (lowercased, no dot). Empty = any.
    public var capturedExtensions: [String] = [
        "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "dmg", "pkg", "iso", "exe", "msi", "apk",
        "mp4", "mkv", "avi", "mov", "webm", "mp3", "flac", "wav", "m4a", "aac", "ogg",
        "pdf", "epub", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "torrent",
    ]
    /// Domains whose downloads are never captured.
    public var excludedDomains: [String] = []
    /// Extensions that are never captured.
    public var excludedExtensions: [String] = []
    /// Minimum size in bytes to capture (0 = any).
    public var minimumCaptureSize: Int64 = 0
    /// Accept cookies forwarded by the extension (stored only in Keychain).
    public var acceptCookies: Bool = true
    public var detectMedia: Bool = true
    /// Show an IDM-style "Download File Info" pop-up for downloads taken over from a browser
    /// (file name, size, folder, Start / Download Later / Cancel). Off = add immediately.
    public var showDownloadPrompt: Bool = true
    /// Register the native messaging host with every detected browser automatically at launch.
    public var autoIntegrateBrowsers: Bool = true
    public init() {}
}

public struct PrivacySettings: Codable, Sendable, Hashable {
    /// Show full peer IP addresses (otherwise last octet masked).
    public var showPeerIPAddresses: Bool = true
    /// Check for application updates (Sparkle: the release feed on GitHub, about once a day). On
    /// by default; no update traffic when off.
    public var checkForUpdates: Bool = true
    /// The user has seen the update setting since checks became on by default (an "off" chosen
    /// after that is kept; the old default "off" from before the update feed existed is not).
    public var updateChecksDecided: Bool = true
    /// Keep history entries for this many days (0 = forever).
    public var historyRetentionDays: Int = 0
    /// Ask before downloading a program (or warn about an archive) from a site the user hasn't
    /// downloaded from before, over plain http, from a bare IP address, or with a disguised name.
    public var warnRiskyDownloads: Bool = true
    /// After a program, installer or disk image downloads: check it with Gatekeeper (signature,
    /// notarization) and, when it is installed, scan it with ClamAV.
    public var checkDownloadedPrograms: Bool = true
    /// Sites the user trusts (registrable domains such as "example.com"): no download warnings.
    public var trustedSites: [String] = []
    public init() {}
}

public struct ResourceSettings: Codable, Sendable, Hashable {
    /// Hard cap on concurrent HTTP connections across all downloads.
    public var maxTotalHTTPConnections: Int = 32
    /// In-memory write buffer per connection (bytes) before flushing to disk.
    public var writeBufferSize: Int = 1 << 20
    /// Interval for persisting progress to SQLite (seconds).
    public var progressPersistInterval: Double = 2
    public init() {}
}

/// Release channel of the site engine (yt-dlp).
public enum SiteEngineChannel: String, Codable, Sendable, CaseIterable, Hashable {
    case stable, nightly
}

/// JavaScript runtime YouTube needs for full quality.
public enum SiteJSRuntimeChoice: Codable, Sendable, Hashable {
    /// Deno downloaded and verified by Nexus (default; runs without file or network access).
    case managedDeno
    /// A Node.js 22+ already installed on the Mac.
    case systemNode(path: String)
    case none
}

/// Where ffmpeg comes from.
public enum SiteFFmpegSource: String, Codable, Sendable, CaseIterable, Hashable {
    case managed, homebrew, none
}

public enum SiteDownloadMode: String, Codable, Sendable, CaseIterable, Hashable {
    case video, audio
}

public enum SiteVideoQuality: String, Codable, Sendable, CaseIterable, Hashable {
    case best
    case p2160 = "2160", p1440 = "1440", p1080 = "1080", p720 = "720", p480 = "480"
    /// Height limit, nil for best.
    public var maxHeight: Int? { Int(rawValue) }
}

public enum SiteAudioFormat: String, Codable, Sendable, CaseIterable, Hashable {
    case m4a, mp3
}

/// When the user's own browser session (cookies) is used for site videos.
public enum SiteCookiesMode: String, Codable, Sendable, CaseIterable, Hashable {
    case off
    /// Offer "Retry using my browser session" after login, bot-check or rate-limit errors.
    case askOnLoginErrors
    /// Always for the sites in ``SiteVideoSettings/cookieSites``.
    case always
}

/// Site video support (YouTube, Dailymotion, Facebook, Instagram, X). Settings key `siteVideo`.
public struct SiteVideoSettings: Codable, Sendable, Hashable {
    /// Turned on once the site tools are installed.
    public var enabled: Bool = false
    public var channel: SiteEngineChannel = .stable
    public var autoUpdate: Bool = true
    /// When the site changed and the newest stable engine still fails, try the newest nightly once.
    public var autoEscalateToNightly: Bool = true
    public var jsRuntime: SiteJSRuntimeChoice = .managedDeno
    public var ffmpegSource: SiteFFmpegSource = .managed
    public var defaultMode: SiteDownloadMode = .video
    public var defaultVideoQuality: SiteVideoQuality = .p1080
    /// Prefer H.264/AAC MP4 files that play everywhere.
    public var preferCompatibleMP4: Bool = true
    public var defaultAudioFormat: SiteAudioFormat = .m4a
    public var cookiesMode: SiteCookiesMode = .askOnLoginErrors
    /// Sites where the browser session may be used (``SiteCookiesMode/always``, or after the user agreed).
    public var cookieSites: [SiteKind] = []
    public var maxConcurrentSiteJobs: Int = 2
    /// Advanced: a yt-dlp the user installed (for example with Homebrew). Empty = the one Nexus installs.
    public var customYtDlpPath: String = ""
    /// Advanced: allow yt-dlp to read the browser's cookie store directly. Off.
    public var allowBrowserCookieStore: Bool = false
    /// The first-use notice (licences, DRM, terms) was shown and accepted.
    public var noticeAcknowledged: Bool = false
    public var lastUpdateCheck: Date?
    public init() {}
}

/// All user-configurable settings. Persisted in the `application_settings` table
/// (one row per top-level section, JSON encoded). Unknown/missing keys fall back to defaults.
public struct AppSettings: Codable, Sendable, Hashable {
    public var general = GeneralSettings()
    public var downloads = DownloadSettings()
    public var torrents = TorrentSettings()
    public var browser = BrowserSettings()
    public var privacy = PrivacySettings()
    public var resources = ResourceSettings()
    public var siteVideo = SiteVideoSettings()

    public init() {}

    public static let `default` = AppSettings()

    /// Clamp values into valid ranges.
    public func sanitized() -> AppSettings {
        var s = self
        s.downloads.connectionsPerDownload = min(32, max(1, s.downloads.connectionsPerDownload))
        s.downloads.maxConcurrentDownloads = min(32, max(1, s.downloads.maxConcurrentDownloads))
        s.downloads.minimumSegmentSize = max(64 * 1024, s.downloads.minimumSegmentSize)
        s.downloads.maxRetries = min(50, max(0, s.downloads.maxRetries))
        s.downloads.connectionTimeoutSeconds = min(600, max(5, s.downloads.connectionTimeoutSeconds))
        s.downloads.globalSpeedLimit = max(0, s.downloads.globalSpeedLimit)
        s.torrents.listenPort = (0...65535).contains(s.torrents.listenPort) ? s.torrents.listenPort : 0
        s.torrents.maxConnections = min(5000, max(10, s.torrents.maxConnections))
        s.torrents.maxConnectionsPerTorrent = min(1000, max(2, s.torrents.maxConnectionsPerTorrent))
        s.torrents.maxActiveDownloads = min(100, max(1, s.torrents.maxActiveDownloads))
        s.torrents.maxActiveSeeds = min(100, max(0, s.torrents.maxActiveSeeds))
        s.torrents.maxActiveTorrents = min(200, max(1, s.torrents.maxActiveTorrents))
        s.torrents.globalDownloadLimit = max(0, s.torrents.globalDownloadLimit)
        s.torrents.globalUploadLimit = max(0, s.torrents.globalUploadLimit)
        s.resources.maxTotalHTTPConnections = min(256, max(1, s.resources.maxTotalHTTPConnections))
        s.resources.writeBufferSize = min(16 << 20, max(64 << 10, s.resources.writeBufferSize))
        s.resources.progressPersistInterval = min(30, max(0.5, s.resources.progressPersistInterval))
        s.browser.capturedExtensions = s.browser.capturedExtensions.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
        s.browser.excludedExtensions = s.browser.excludedExtensions.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
        s.browser.excludedDomains = s.browser.excludedDomains.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        s.siteVideo.maxConcurrentSiteJobs = min(4, max(1, s.siteVideo.maxConcurrentSiteJobs))
        return s
    }
}

// Tolerant decoding: missing keys use defaults so settings survive upgrades.
extension GeneralSettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? theme
        defaultDownloadDirectory = try c.decodeIfPresent(String.self, forKey: .defaultDownloadDirectory) ?? defaultDownloadDirectory
        organizeByCategory = try c.decodeIfPresent(Bool.self, forKey: .organizeByCategory) ?? organizeByCategory
        fileConflictPolicy = try c.decodeIfPresent(FileConflictPolicy.self, forKey: .fileConflictPolicy) ?? fileConflictPolicy
        showNotifications = try c.decodeIfPresent(Bool.self, forKey: .showNotifications) ?? showNotifications
        keepRunningInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .keepRunningInMenuBar) ?? keepRunningInMenuBar
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? launchAtLogin
        autoResumeOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoResumeOnLaunch) ?? autoResumeOnLaunch
        confirmBeforeDeletingFiles = try c.decodeIfPresent(Bool.self, forKey: .confirmBeforeDeletingFiles) ?? confirmBeforeDeletingFiles
        monitorClipboard = try c.decodeIfPresent(Bool.self, forKey: .monitorClipboard) ?? monitorClipboard
    }
}

extension DownloadSettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connectionsPerDownload = try c.decodeIfPresent(Int.self, forKey: .connectionsPerDownload) ?? connectionsPerDownload
        maxConcurrentDownloads = try c.decodeIfPresent(Int.self, forKey: .maxConcurrentDownloads) ?? maxConcurrentDownloads
        minimumSegmentSize = try c.decodeIfPresent(Int64.self, forKey: .minimumSegmentSize) ?? minimumSegmentSize
        globalSpeedLimit = try c.decodeIfPresent(Int64.self, forKey: .globalSpeedLimit) ?? globalSpeedLimit
        maxRetries = try c.decodeIfPresent(Int.self, forKey: .maxRetries) ?? maxRetries
        retryBaseDelaySeconds = try c.decodeIfPresent(Double.self, forKey: .retryBaseDelaySeconds) ?? retryBaseDelaySeconds
        connectionTimeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .connectionTimeoutSeconds) ?? connectionTimeoutSeconds
        adaptiveConnections = try c.decodeIfPresent(Bool.self, forKey: .adaptiveConnections) ?? adaptiveConnections
        computeSHA256OnCompletion = try c.decodeIfPresent(Bool.self, forKey: .computeSHA256OnCompletion) ?? computeSHA256OnCompletion
        userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent) ?? userAgent
        keepAwakeWhileDownloading = try c.decodeIfPresent(Bool.self, forKey: .keepAwakeWhileDownloading) ?? keepAwakeWhileDownloading
        allowInsecureRedirects = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureRedirects) ?? allowInsecureRedirects
        detectDuplicates = try c.decodeIfPresent(Bool.self, forKey: .detectDuplicates) ?? detectDuplicates
        proxy = try c.decodeIfPresent(ProxySettings.self, forKey: .proxy) ?? proxy
    }
}

extension TorrentSettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        listenPort = try c.decodeIfPresent(Int.self, forKey: .listenPort) ?? listenPort
        enableDHT = try c.decodeIfPresent(Bool.self, forKey: .enableDHT) ?? enableDHT
        enablePEX = try c.decodeIfPresent(Bool.self, forKey: .enablePEX) ?? enablePEX
        enableLSD = try c.decodeIfPresent(Bool.self, forKey: .enableLSD) ?? enableLSD
        enableUPnP = try c.decodeIfPresent(Bool.self, forKey: .enableUPnP) ?? enableUPnP
        enableNATPMP = try c.decodeIfPresent(Bool.self, forKey: .enableNATPMP) ?? enableNATPMP
        encryption = try c.decodeIfPresent(TorrentEncryptionMode.self, forKey: .encryption) ?? encryption
        globalDownloadLimit = try c.decodeIfPresent(Int64.self, forKey: .globalDownloadLimit) ?? globalDownloadLimit
        globalUploadLimit = try c.decodeIfPresent(Int64.self, forKey: .globalUploadLimit) ?? globalUploadLimit
        maxConnections = try c.decodeIfPresent(Int.self, forKey: .maxConnections) ?? maxConnections
        maxConnectionsPerTorrent = try c.decodeIfPresent(Int.self, forKey: .maxConnectionsPerTorrent) ?? maxConnectionsPerTorrent
        maxUploadSlotsPerTorrent = try c.decodeIfPresent(Int.self, forKey: .maxUploadSlotsPerTorrent) ?? maxUploadSlotsPerTorrent
        maxActiveDownloads = try c.decodeIfPresent(Int.self, forKey: .maxActiveDownloads) ?? maxActiveDownloads
        maxActiveSeeds = try c.decodeIfPresent(Int.self, forKey: .maxActiveSeeds) ?? maxActiveSeeds
        maxActiveTorrents = try c.decodeIfPresent(Int.self, forKey: .maxActiveTorrents) ?? maxActiveTorrents
        seedRatioLimit = try c.decodeIfPresent(Double.self, forKey: .seedRatioLimit) ?? (c.contains(.seedRatioLimit) ? nil : seedRatioLimit)
        seedTimeLimitMinutes = try c.decodeIfPresent(Int.self, forKey: .seedTimeLimitMinutes) ?? (c.contains(.seedTimeLimitMinutes) ? nil : seedTimeLimitMinutes)
        seedIndefinitely = try c.decodeIfPresent(Bool.self, forKey: .seedIndefinitely) ?? seedIndefinitely
        defaultSavePath = try c.decodeIfPresent(String.self, forKey: .defaultSavePath) ?? defaultSavePath
        preallocateFiles = try c.decodeIfPresent(Bool.self, forKey: .preallocateFiles) ?? preallocateFiles
        anonymousMode = try c.decodeIfPresent(Bool.self, forKey: .anonymousMode) ?? anonymousMode
        askForFileSelection = try c.decodeIfPresent(Bool.self, forKey: .askForFileSelection) ?? askForFileSelection
    }
}

extension TorrentSettings {
    enum CodingKeys: String, CodingKey {
        case listenPort, enableDHT, enablePEX, enableLSD, enableUPnP, enableNATPMP, encryption
        case globalDownloadLimit, globalUploadLimit, maxConnections, maxConnectionsPerTorrent
        case maxUploadSlotsPerTorrent, maxActiveDownloads, maxActiveSeeds, maxActiveTorrents
        case seedRatioLimit, seedTimeLimitMinutes, seedIndefinitely, defaultSavePath
        case preallocateFiles, anonymousMode, askForFileSelection
    }

    /// Encodes optional limits as explicit `null` so "no limit" survives a round trip
    /// (a missing key would otherwise decode to the default limit).
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(listenPort, forKey: .listenPort)
        try c.encode(enableDHT, forKey: .enableDHT)
        try c.encode(enablePEX, forKey: .enablePEX)
        try c.encode(enableLSD, forKey: .enableLSD)
        try c.encode(enableUPnP, forKey: .enableUPnP)
        try c.encode(enableNATPMP, forKey: .enableNATPMP)
        try c.encode(encryption, forKey: .encryption)
        try c.encode(globalDownloadLimit, forKey: .globalDownloadLimit)
        try c.encode(globalUploadLimit, forKey: .globalUploadLimit)
        try c.encode(maxConnections, forKey: .maxConnections)
        try c.encode(maxConnectionsPerTorrent, forKey: .maxConnectionsPerTorrent)
        try c.encode(maxUploadSlotsPerTorrent, forKey: .maxUploadSlotsPerTorrent)
        try c.encode(maxActiveDownloads, forKey: .maxActiveDownloads)
        try c.encode(maxActiveSeeds, forKey: .maxActiveSeeds)
        try c.encode(maxActiveTorrents, forKey: .maxActiveTorrents)
        try c.encode(seedRatioLimit, forKey: .seedRatioLimit)
        try c.encode(seedTimeLimitMinutes, forKey: .seedTimeLimitMinutes)
        try c.encode(seedIndefinitely, forKey: .seedIndefinitely)
        try c.encode(defaultSavePath, forKey: .defaultSavePath)
        try c.encode(preallocateFiles, forKey: .preallocateFiles)
        try c.encode(anonymousMode, forKey: .anonymousMode)
        try c.encode(askForFileSelection, forKey: .askForFileSelection)
    }
}

extension BrowserSettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        captureEnabled = try c.decodeIfPresent(Bool.self, forKey: .captureEnabled) ?? captureEnabled
        capturedExtensions = try c.decodeIfPresent([String].self, forKey: .capturedExtensions) ?? capturedExtensions
        excludedDomains = try c.decodeIfPresent([String].self, forKey: .excludedDomains) ?? excludedDomains
        excludedExtensions = try c.decodeIfPresent([String].self, forKey: .excludedExtensions) ?? excludedExtensions
        minimumCaptureSize = try c.decodeIfPresent(Int64.self, forKey: .minimumCaptureSize) ?? minimumCaptureSize
        acceptCookies = try c.decodeIfPresent(Bool.self, forKey: .acceptCookies) ?? acceptCookies
        detectMedia = try c.decodeIfPresent(Bool.self, forKey: .detectMedia) ?? detectMedia
        showDownloadPrompt = try c.decodeIfPresent(Bool.self, forKey: .showDownloadPrompt) ?? showDownloadPrompt
        autoIntegrateBrowsers = try c.decodeIfPresent(Bool.self, forKey: .autoIntegrateBrowsers) ?? autoIntegrateBrowsers
    }
}

extension PrivacySettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showPeerIPAddresses = try c.decodeIfPresent(Bool.self, forKey: .showPeerIPAddresses) ?? showPeerIPAddresses
        updateChecksDecided = (try? c.decodeIfPresent(Bool.self, forKey: .updateChecksDecided)) ?? false
        // Before the update feed existed, "off" was only the default: checks are on from now on.
        checkForUpdates = updateChecksDecided
            ? (try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? checkForUpdates)
            : true
        updateChecksDecided = true
        historyRetentionDays = try c.decodeIfPresent(Int.self, forKey: .historyRetentionDays) ?? historyRetentionDays
        warnRiskyDownloads = (try? c.decodeIfPresent(Bool.self, forKey: .warnRiskyDownloads)) ?? warnRiskyDownloads
        checkDownloadedPrograms = (try? c.decodeIfPresent(Bool.self, forKey: .checkDownloadedPrograms)) ?? checkDownloadedPrograms
        trustedSites = ((try? c.decodeIfPresent([String].self, forKey: .trustedSites)) ?? nil)?
            .map { DownloadSafety.registrableDomain($0) }.filter { !$0.isEmpty } ?? trustedSites
    }
}

extension ResourceSettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxTotalHTTPConnections = try c.decodeIfPresent(Int.self, forKey: .maxTotalHTTPConnections) ?? maxTotalHTTPConnections
        writeBufferSize = try c.decodeIfPresent(Int.self, forKey: .writeBufferSize) ?? writeBufferSize
        progressPersistInterval = try c.decodeIfPresent(Double.self, forKey: .progressPersistInterval) ?? progressPersistInterval
    }
}

extension ProxySettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(ProxyKind.self, forKey: .kind) ?? kind
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? host
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? port
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? username
        hasPassword = try c.decodeIfPresent(Bool.self, forKey: .hasPassword) ?? hasPassword
        applyToTorrents = try c.decodeIfPresent(Bool.self, forKey: .applyToTorrents) ?? applyToTorrents
    }
}

extension AppSettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        general = try c.decodeIfPresent(GeneralSettings.self, forKey: .general) ?? general
        downloads = try c.decodeIfPresent(DownloadSettings.self, forKey: .downloads) ?? downloads
        torrents = try c.decodeIfPresent(TorrentSettings.self, forKey: .torrents) ?? torrents
        browser = try c.decodeIfPresent(BrowserSettings.self, forKey: .browser) ?? browser
        privacy = try c.decodeIfPresent(PrivacySettings.self, forKey: .privacy) ?? privacy
        resources = try c.decodeIfPresent(ResourceSettings.self, forKey: .resources) ?? resources
        siteVideo = try c.decodeIfPresent(SiteVideoSettings.self, forKey: .siteVideo) ?? siteVideo
    }
}

extension SiteVideoSettings {
    /// Tolerant: missing members use defaults, and so do values this build does not know
    /// (for example a channel added by a newer version).
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil
        }
        enabled = value(Bool.self, .enabled) ?? enabled
        channel = value(SiteEngineChannel.self, .channel) ?? channel
        autoUpdate = value(Bool.self, .autoUpdate) ?? autoUpdate
        autoEscalateToNightly = value(Bool.self, .autoEscalateToNightly) ?? autoEscalateToNightly
        jsRuntime = value(SiteJSRuntimeChoice.self, .jsRuntime) ?? jsRuntime
        ffmpegSource = value(SiteFFmpegSource.self, .ffmpegSource) ?? ffmpegSource
        defaultMode = value(SiteDownloadMode.self, .defaultMode) ?? defaultMode
        defaultVideoQuality = value(SiteVideoQuality.self, .defaultVideoQuality) ?? defaultVideoQuality
        preferCompatibleMP4 = value(Bool.self, .preferCompatibleMP4) ?? preferCompatibleMP4
        defaultAudioFormat = value(SiteAudioFormat.self, .defaultAudioFormat) ?? defaultAudioFormat
        cookiesMode = value(SiteCookiesMode.self, .cookiesMode) ?? cookiesMode
        if let raw = value([String].self, .cookieSites) {
            cookieSites = raw.compactMap(SiteKind.init(rawValue:))
        }
        maxConcurrentSiteJobs = value(Int.self, .maxConcurrentSiteJobs) ?? maxConcurrentSiteJobs
        customYtDlpPath = value(String.self, .customYtDlpPath) ?? customYtDlpPath
        allowBrowserCookieStore = value(Bool.self, .allowBrowserCookieStore) ?? allowBrowserCookieStore
        noticeAcknowledged = value(Bool.self, .noticeAcknowledged) ?? noticeAcknowledged
        lastUpdateCheck = value(Date.self, .lastUpdateCheck)
    }
}
