import Foundation
import NexusCore

/// Reads a site page's qualities with `yt-dlp -J` (90 s timeout, stdout ≤ 64 MiB, stderr ring
/// 256 KiB) and plans the picker rows.
///
/// Cookies: YouTube runs without them first (logged-in runs can hit a DRM-only experiment) and
/// retries with them only after a login, bot-check or private-video error; other sites use them
/// from the start when the caller passes them (the user opted in). A run that found no formats
/// with cookies is retried once without. "Site changed" errors update the engine once and retry.
public struct SiteMediaResolver: SiteMediaResolving {
    private let toolchains: any SiteToolchainProviding
    private let temporaryRoot: URL
    private let options: @Sendable () async -> SiteRunOptions
    private let capabilities: @Sendable (SiteToolchain) async -> SitePlannerCapabilities
    private let updater: (any SiteEngineUpdating)?
    private let timeout: TimeInterval
    private let termination: ChildTerminationPolicy

    public static let maxJSONBytes = 64 << 20

    /// - Parameters:
    ///   - temporaryRoot: `AppPaths.temporaryDirectory`; each run gets a private `resolve-<uuid>` folder.
    ///   - capabilities: planner settings for a toolchain (default: ffmpeg/JS from the toolchain,
    ///     compatible MP4 preferred).
    public init(toolchains: any SiteToolchainProviding, temporaryRoot: URL,
                options: @escaping @Sendable () async -> SiteRunOptions = { SiteRunOptions() },
                capabilities: (@Sendable (SiteToolchain) async -> SitePlannerCapabilities)? = nil,
                updater: (any SiteEngineUpdating)? = nil, timeout: TimeInterval = 90,
                termination: ChildTerminationPolicy = .standard) {
        self.toolchains = toolchains
        self.temporaryRoot = temporaryRoot
        self.options = options
        self.capabilities = capabilities ?? { toolchain in
            SitePlannerCapabilities(hasFFmpeg: toolchain.hasFFmpeg, preferCompatibleMP4: true,
                                    hasJSRuntime: toolchain.jsRuntime != nil)
        }
        self.updater = updater
        self.timeout = timeout
        self.termination = termination
    }

    public func resolve(pageURL: URL, cookieHeader: String?, userAgent: String?) async throws -> SiteMediaInfo {
        let page = try YtDlpArgumentBuilder.validatedPage(pageURL)
        let cookies = cookieHeader?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        var useCookies = cookies != nil && page.site != .youtube && page.site != .web
        var updated = false
        var lastError: (any Error)?
        for _ in 0..<4 {
            do {
                return try await attempt(page, cookies: useCookies ? cookies : nil, userAgent: userAgent)
            } catch NexusError.siteMedia(let kind, let message) {
                lastError = NexusError.siteMedia(kind, message)
                switch kind {
                case .loginRequired, .botCheck, .noAccess:
                    guard !useCookies, cookies != nil else { throw NexusError.siteMedia(kind, message) }
                    useCookies = true
                    continue
                case .noFormats:
                    guard useCookies else { throw NexusError.siteMedia(kind, message) }
                    useCookies = false
                    continue
                case .siteChanged where !updated:
                    updated = true
                    if let updater, await updater.refreshEngineAfterSiteChange() { continue }
                    throw NexusError.siteMedia(.siteChanged, Self.siteChangedFinalMessage)
                case .siteChanged:
                    throw NexusError.siteMedia(.siteChanged, Self.siteChangedFinalMessage)
                default:
                    throw NexusError.siteMedia(kind, message)
                }
            }
        }
        throw lastError ?? NexusError.siteMedia(.unknown, StderrClassifier.message(for: .unknown, site: page.site))
    }

    static let siteChangedFinalMessage = "The site changed and the site engine can't read it yet. Try again later."

    private func attempt(_ page: SitePageMatch, cookies: String?, userAgent: String?, depth: Int = 0) async throws -> SiteMediaInfo {
        let toolchain = try await toolchains.toolchain()
        // A page on any other site may hold several videos: listed first (flat), not each read in full.
        let flat = page.site == .web
        let output = try await runEngine(page: page, cookies: cookies, userAgent: userAgent, toolchain: toolchain, mode: "resolve") { cookieFile, runOptions in
            try YtDlpArgumentBuilder.resolveArguments(pageURL: page.canonicalURL, toolchain: toolchain, cookieFile: cookieFile,
                                                      userAgent: userAgent, options: runOptions, flat: flat)
        }
        if flat, let root = try? JSONDecoder().decode(YtDlpInfo.self, from: output.stdout), root.entries != nil {
            let playlist = Self.playlistInfo(root, site: page.site, pageURL: page.canonicalURL)
            if playlist.entries.count == 1, depth == 0, let only = playlist.entries.first,
               let next = SitePageClassifier.pageForSiteEngine(only.url) {
                // One video on the page (often a player from another site): read that video itself.
                return try await attempt(next, cookies: nil, userAgent: nil, depth: depth + 1)
            }
            if playlist.entries.count > 1 {
                var info = SiteMediaInfo(site: page.site, pageURL: page.canonicalURL, title: playlist.title,
                                         uploader: playlist.uploader, engineVersion: toolchain.ytDlpVersion)
                info.playlist = playlist
                return info
            }
            throw NexusError.siteMedia(.unsupported, StderrClassifier.message(for: .unsupported, site: page.site))
        }
        var info = try SiteFormatPlanner.plan(json: output.stdout, pageURL: page.canonicalURL, site: page.site,
                                              capabilities: await capabilities(toolchain),
                                              engineVersion: toolchain.ytDlpVersion)
        for notice in StderrClassifier.notices(stderr: output.stderr, site: page.site) where !info.notices.contains(notice) {
            info.notices.insert(notice, at: 0)
        }
        return info
    }

    // MARK: Playlists

    public func resolvePlaylist(pageURL: URL) async throws -> SitePlaylistInfo {
        guard let page = SitePageClassifier.playlist(pageURL).map({ SitePageMatch(site: $0.site, canonicalURL: $0.canonicalURL, mediaID: $0.playlistID) })
                ?? SitePageClassifier.pageForSiteEngine(pageURL) else {
            throw NexusError.siteMedia(.unsupported, StderrClassifier.message(for: .unsupported, site: nil))
        }
        let toolchain = try await toolchains.toolchain()
        let output = try await runEngine(page: page, cookies: nil, userAgent: nil, toolchain: toolchain, mode: "playlist") { _, runOptions in
            try YtDlpArgumentBuilder.playlistArguments(pageURL: page.canonicalURL, toolchain: toolchain, options: runOptions)
        }
        guard let root = try? JSONDecoder().decode(YtDlpInfo.self, from: output.stdout) else {
            throw NexusError.siteMedia(.unknown, "The site engine returned data Nexus can't read.")
        }
        guard root.entries != nil else {
            // Not a list after all: one video, which the quality picker handles.
            return SitePlaylistInfo(site: page.site, pageURL: page.canonicalURL, title: root.title ?? "Video",
                                    entries: [SitePlaylistEntry(index: 1, url: page.canonicalURL, title: root.title ?? "Video",
                                                                durationSeconds: root.duration)])
        }
        let info = Self.playlistInfo(root, site: page.site, pageURL: page.canonicalURL)
        guard !info.entries.isEmpty else {
            throw NexusError.siteMedia(.noVideo, "This playlist has no videos Nexus can download.")
        }
        return info
    }

    /// The videos of a flat playlist document: each entry's own page, in order. Entries without a
    /// page Nexus can read, and private or deleted videos, are left out and counted.
    static func playlistInfo(_ root: YtDlpInfo, site: SiteKind, pageURL: URL) -> SitePlaylistInfo {
        var entries: [SitePlaylistEntry] = []
        var skipped = 0
        let listPage = SitePageClassifier.pageForSiteEngine(pageURL)?.canonicalURL ?? pageURL
        for (offset, entry) in (root.entries ?? []).enumerated() {
            let title = (entry.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if ["[private video]", "[deleted video]", "[unavailable video]"].contains(title.lowercased()) { skipped += 1; continue }
            guard let raw = entry.webpageURL ?? entry.entryURL, let url = URL(string: raw),
                  var page = SitePageClassifier.pageForSiteEngine(url) else { skipped += 1; continue }
            // Several videos on one page often all carry the page's own address; their direct media
            // link (when they have one) tells them apart.
            if page.canonicalURL == listPage, let direct = entry.entryURL.flatMap(URL.init(string:)),
               let directPage = SitePageClassifier.pageForSiteEngine(direct), directPage.canonicalURL != listPage {
                page = directPage
            }
            entries.append(SitePlaylistEntry(index: offset + 1, url: page.canonicalURL,
                                             title: title.isEmpty ? (entry.id ?? "Video \(offset + 1)") : title,
                                             durationSeconds: entry.duration))
        }
        // Entries without an address of their own (the page's, or one several of them share) are
        // downloaded from the page by their position on it.
        let uses = Dictionary(grouping: entries, by: \.url).mapValues(\.count)
        for i in entries.indices where entries[i].url == listPage || (uses[entries[i].url] ?? 0) > 1 {
            entries[i].url = listPage
            entries[i].pagePosition = entries[i].index
        }
        let title = (root.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return SitePlaylistInfo(site: site, pageURL: pageURL, title: title.isEmpty ? "Playlist" : title,
                                uploader: root.uploader ?? root.channel, entries: entries,
                                totalCount: root.playlistCount, skippedCount: skipped)
    }

    // MARK: Running the engine

    /// Runs the site engine once in a private work folder (deleted afterwards, cookie file first).
    private func runEngine(page: SitePageMatch, cookies: String?, userAgent: String?, toolchain: SiteToolchain, mode: String,
                           arguments: (URL?, SiteRunOptions) throws -> [String]) async throws -> (stdout: Data, stderr: String) {
        try toolchain.prepareRuntimeDirectories()
        try SiteFiles.makePrivateDirectory(temporaryRoot)
        let work = temporaryRoot.appendingPathComponent("resolve-\(UUID().uuidString)", isDirectory: true)
        let tmp = work.appendingPathComponent("tmp", isDirectory: true)
        try SiteFiles.makePrivateDirectory(work)
        try SiteFiles.makePrivateDirectory(tmp)
        defer {
            NetscapeCookieWriter.remove(in: work)
            try? FileManager.default.removeItem(at: work)
        }
        // Never a browser session for a page on another site.
        let cookieFile = page.site == .web ? nil
            : try cookies.map { try NetscapeCookieWriter.write(cookieHeader: $0, site: page.site, in: work) }
        let runOptions = await options()
        let args = try arguments(cookieFile, runOptions)
        NexusLog.siteMedia.info("\(mode, privacy: .public) \(YtDlpArgumentBuilder.logSummary(hasCookies: cookieFile != nil, hasProxy: runOptions.proxyURL != nil, hasRateLimit: false, mode: mode, engineVersion: toolchain.ytDlpVersion), privacy: .public)")
        let config = ChildProcessConfiguration(
            executable: toolchain.ytDlp, arguments: args, environment: toolchain.environment(temporaryDirectory: tmp),
            workingDirectory: work, timeout: timeout, stdout: .capture(maxBytes: Self.maxJSONBytes),
            termination: termination)
        let result = try await ChildProcess.run(config)
        if result.stdoutOverflow {
            throw NexusError.siteMedia(.unknown, "The site engine returned more data than Nexus accepts.")
        }
        if result.timedOut {
            throw NexusError.siteMedia(.network, "\(page.site == .web ? "The site" : page.site.displayName) took too long to answer. Try again.")
        }
        guard result.exitCode == 0 else {
            throw StderrClassifier.classify(stderr: result.stderrText, exitCode: result.exitCode, site: page.site).error
        }
        return (result.stdout, result.stderrText)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
