import Foundation
import NexusCore

/// Video pages (YouTube, LinkedIn and many other sites) in the media sheet: first-use install
/// with consent, quality picker (Video | Audio), the user's own session only after they allow it.
extension MediaSheetViewModel {
    /// Shown before anything is installed (spec section 3, "Consent and licensing").
    static let siteNotice =
        "Nexus needs three free tools to download videos and audio from YouTube, Dailymotion, Facebook, "
        + "Instagram, X, LinkedIn and many other sites. It installs them once from their official releases "
        + "and keeps them up to date: "
        + "yt-dlp (the site engine, GPLv3+), Deno (the JavaScript runtime YouTube needs, MIT) and ffmpeg "
        + "(joins video and audio, makes MP3, GPL). They run as separate programs and are checked against "
        + "their published checksums before use. About 130 MB."
    static let siteTermsNotice =
        "Only download what you're allowed to save; many sites' terms limit downloading. DRM-protected "
        + "video is never downloaded, and your browser session is used only if you allow it and stays on this Mac."

    /// The candidate's site: a named site's video or playlist page, else `.web` (any other site).
    var site: SiteKind? {
        SitePageClassifier.classify(candidate.url)?.site ?? SitePageClassifier.playlist(candidate.url)?.site
            ?? SitePageClassifier.webPage(candidate.url)?.site
    }

    var isWaitingForGitHub: Bool {
        if case .waitingForGitHub = state { return true }
        return false
    }

    var isInstallFailed: Bool {
        if case .installFailed = state { return true }
        return false
    }

    var siteInfo: SiteMediaInfo? {
        if case .site(let info) = state { return info }
        return nil
    }

    var siteRows: [SiteFormatRow] {
        guard let info = siteInfo else { return [] }
        return siteMode == .video ? info.videoRows : info.audioRows
    }

    var selectedSiteRow: SiteFormatRow? {
        siteRows.first { $0.id == selectedSiteRowID && $0.isAvailable }
    }

    /// "Retry using my browser session": only for sign-in style failures, when the browser sent the
    /// session for this page, the user hasn't turned the feature off, and it wasn't already used.
    var canRetryWithSession: Bool {
        guard let kind = siteFailureKind, !usedSession, candidate.cookieHeader != nil,
              model.settings.siteVideo.cookiesMode != .off else { return false }
        return Self.sessionHelps(kind)
    }

    nonisolated static func sessionHelps(_ kind: SiteFailureKind) -> Bool {
        [.loginRequired, .botCheck, .noAccess].contains(kind)
    }

    /// Default row: the best video at or under the preferred height, or the preferred audio format.
    /// Rows come best first.
    nonisolated static func defaultSiteRow(_ rows: [SiteFormatRow], mode: SiteFormatRow.Mode, maxHeight: Int?,
                                           audioFormat: SiteAudioFormat) -> String? {
        let available = rows.filter(\.isAvailable)
        switch mode {
        case .video:
            if let maxHeight, let row = available.first(where: { ($0.height ?? 0) <= maxHeight }) { return row.id }
            return available.first?.id
        case .audio:
            let wantMP3 = audioFormat == .mp3
            return (available.first { ($0.variant.audioConvert == "mp3") == wantMP3 } ?? available.first)?.id
        }
    }

    func selectDefaultSiteRow() {
        let prefs = model.settings.siteVideo
        selectedSiteRowID = Self.defaultSiteRow(siteRows, mode: siteMode, maxHeight: prefs.defaultVideoQuality.maxHeight,
                                                audioFormat: prefs.defaultAudioFormat)
    }

    /// Resolves the page. `useSession` is set only by the user's "Retry using my browser session".
    func loadSite(useSession: Bool = false) async {
        state = .loading
        siteFailureKind = nil
        guard let resolver = model.services.siteMedia, let tools = model.services.siteTools else {
            state = .failed("Site video support isn't available in this build.")
            return
        }
        // Every component the settings call for must be there. An install that stopped after
        // yt-dlp (pop-up closed, GitHub limit, failed download) asks again and installs the rest.
        guard await tools.toolsStatus().isComplete else {
            state = .needsInstall
            return
        }
        if isPlaylistAddress {
            await loadPlaylist()
            return
        }
        let prefs = model.settings.siteVideo
        let allowedAlways = prefs.cookiesMode == .always && site.map { prefs.cookieSites.contains($0) } == true
        usedSession = (useSession || allowedAlways) && candidate.cookieHeader != nil
        do {
            let info = try await resolver.resolve(pageURL: candidate.url,
                                                  cookieHeader: usedSession ? candidate.cookieHeader : nil,
                                                  userAgent: usedSession ? candidate.userAgent : nil)
            if let playlist = info.playlist {
                // The page holds several videos: the user picks which.
                showPlaylist(playlist)
                return
            }
            if info.isProtected {
                state = .protected
                return
            }
            if info.isLive {
                state = .failed("This is a live stream. Live video has no end, so it can't be saved as a file.")
                return
            }
            // The preferred mode, unless the page has nothing in it (a silent clip has no audio
            // rows; then Video, and the other way round).
            let hasVideo = info.videoRows.contains(where: \.isAvailable)
            let hasAudio = info.audioRows.contains(where: \.isAvailable)
            switch prefs.defaultMode {
            case .audio: siteMode = hasAudio || !hasVideo ? .audio : .video
            case .video: siteMode = hasVideo || !hasAudio ? .video : .audio
            }
            state = .site(info)
            selectDefaultSiteRow()
        } catch NexusError.protectedContent {
            state = .protected
        } catch let NexusError.siteMedia(kind, message) {
            siteFailureKind = kind
            state = .failed(message)
            NexusLog.media.error("Site page could not be read: \(kind.rawValue, privacy: .public)")
        } catch {
            state = .failed((error as? NexusError)?.errorDescription ?? error.localizedDescription)
        }
    }

    func setSiteMode(_ mode: SiteFormatRow.Mode) {
        guard mode != siteMode else { return }
        siteMode = mode
        selectDefaultSiteRow()
    }

    /// Downloads and verifies yt-dlp, Deno and ffmpeg, then reads the page.
    /// Starts the install (the Install button); closing the pop-up cancels it.
    func startInstall() {
        installTask?.cancel()
        installTask = Task { [weak self] in await self?.installSiteTools() }
    }

    func cancelInstall() {
        installTask?.cancel()
        installTask = nil
    }

    /// Downloads and verifies yt-dlp, Deno and ffmpeg, then reads the page. When GitHub is
    /// rate-limiting this network (60 requests an hour, shared with every app on it), the same fully
    /// verified install is retried automatically instead of failing: no check is ever skipped.
    func installSiteTools(maxAttempts: Int = 90) async {
        guard let tools = model.services.siteTools else { return }
        for attempt in 1...maxAttempts {
            if Task.isCancelled { return }
            state = .installing
            do {
                try await tools.install([.ytDlp, .deno, .ffmpeg])
                await model.updateSettings {
                    $0.siteVideo.enabled = true
                    $0.siteVideo.noticeAcknowledged = true
                }
                await loadSite()
                return
            } catch let NexusError.siteMedia(.rateLimited, message) where attempt < maxAttempts {
                state = .waitingForGitHub(message + " Nexus will try again automatically; you can leave this open.")
                do { try await Task.sleep(for: installRetryInterval) } catch { return }
            } catch {
                if error is CancellationError || Task.isCancelled { return }
                let why = (error as? NexusError)?.errorDescription ?? error.localizedDescription
                state = .installFailed(why)
                return
            }
        }
    }

    /// File name: "<clean title> [<height>p].<ext>"; audio has no resolution part.
    nonisolated static func siteFileName(title: String, row: SiteFormatRow) -> String {
        var variant = row.variant
        variant.height = row.mode == .audio ? nil : (row.height ?? variant.height)
        return fileName(title: title, variant: variant)
    }

    func makeSiteRequest(info: SiteMediaInfo, row: SiteFormatRow) throws -> NewDownloadRequest {
        let json = try JSONEncoder().encode(row.variant)
        guard let text = String(data: json, encoding: .utf8) else { throw NexusError.invalidArgument("variant encoding") }
        let name = MediaTitle.clean(info.title, pageURL: info.pageURL) ?? title
        // Choices made in the New Download form (⌘N) apply; otherwise the defaults do.
        let options = candidate.siteOptions ?? SiteDownloadOptions()
        return NewDownloadRequest(url: info.pageURL, kind: .site, source: .media,
                                  fileName: Self.siteFileName(title: name, row: row),
                                  destinationDirectory: options.destinationDirectory,
                                  categoryID: options.categoryID
                                      ?? (row.mode == .audio ? CategoryClassifier.musicID : CategoryClassifier.videosID),
                                  queueID: options.queueID, priority: options.priority,
                                  cookies: usedSession ? candidate.cookieHeader : nil,
                                  userAgent: usedSession ? candidate.userAgent : nil,
                                  speedLimit: options.speedLimit, startImmediately: options.startImmediately,
                                  allowDuplicate: true, mediaVariantJSON: text)
    }

    func downloadSite(_ info: SiteMediaInfo) async -> Bool {
        guard let row = selectedSiteRow, !isSubmitting else { return false }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let item = try await model.services.downloads.add(makeSiteRequest(info: info, row: row))
            model.downloads.insertIfAbsent(item)
            return true
        } catch {
            model.coordinator.report(error, context: "Download video")
            return false
        }
    }
}
