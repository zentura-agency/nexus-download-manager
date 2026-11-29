import Foundation
import NexusCore

/// Playlists, channels and pages with several videos in the media sheet: the site engine lists the
/// videos (titles and pages, not their formats); the user picks which, video or audio and the
/// quality; each becomes its own site download, whose formats yt-dlp picks with a format sort.
extension MediaSheetViewModel {
    /// The sheet was opened for a playlist or channel address (not one video).
    var isPlaylistAddress: Bool {
        SitePageClassifier.playlist(candidate.url) != nil && SitePageClassifier.classify(candidate.url) == nil
    }

    var playlistInfo: SitePlaylistInfo? {
        if case .playlist(let info) = state { return info }
        return nil
    }

    /// Entries shown with the current filter.
    var visiblePlaylistEntries: [SitePlaylistEntry] {
        guard let info = playlistInfo else { return [] }
        let needle = playlistFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return info.entries }
        return info.entries.filter { $0.title.lowercased().contains(needle) }
    }

    var selectedPlaylistEntries: [SitePlaylistEntry] {
        playlistInfo?.entries.filter { playlistSelection.contains($0.id) } ?? []
    }

    /// Lists the videos of the candidate's page (also "Choose Items…" for a multi-item post).
    func loadPlaylist() async {
        guard let resolver = model.services.siteMedia else {
            state = .failed("Site video support isn't available in this build.")
            return
        }
        state = .loading
        do {
            showPlaylist(try await resolver.resolvePlaylist(pageURL: candidate.url))
        } catch let NexusError.siteMedia(kind, message) {
            siteFailureKind = kind
            state = .failed(message)
        } catch {
            state = .failed((error as? NexusError)?.errorDescription ?? error.localizedDescription)
        }
    }

    func showPlaylist(_ info: SitePlaylistInfo) {
        let prefs = model.settings.siteVideo
        playlistMode = prefs.defaultMode == .audio ? .audio : .video
        playlistQuality = prefs.defaultVideoQuality
        playlistAudioFormat = prefs.defaultAudioFormat
        playlistSelection = Set(info.entries.map(\.id))
        playlistFilter = ""
        state = .playlist(info)
    }

    func selectAllVisible(_ on: Bool) {
        for entry in visiblePlaylistEntries {
            if on { playlistSelection.insert(entry.id) } else { playlistSelection.remove(entry.id) }
        }
    }

    func togglePlaylistEntry(_ entry: SitePlaylistEntry) {
        if playlistSelection.contains(entry.id) { playlistSelection.remove(entry.id) } else { playlistSelection.insert(entry.id) }
    }

    // MARK: Requests (pure)

    /// The stored selection of one playlist item: chosen by yt-dlp's format sort at download time,
    /// always the same container (so the file name made now stays right).
    /// `pagePosition`: for a video without an address of its own, its position on the page
    /// (the engine downloads just that one with --playlist-items).
    nonisolated static func playlistVariant(entryURL: URL, mode: SiteFormatRow.Mode, maxHeight: Int?,
                                            audioFormat: SiteAudioFormat, preferMP4: Bool,
                                            pagePosition: Int? = nil) -> MediaVariant {
        switch mode {
        case .audio:
            let ext = audioFormat == .mp3 ? "mp3" : "m4a"
            return MediaVariant(id: "playlist-audio", kind: .sitePage, url: entryURL, outputExtension: ext,
                                label: ext.uppercased(), pageURL: entryURL, formatSelector: "ba/b", fallbackSelector: "ba/b",
                                audioOnly: true, audioConvert: ext, playlistIndex: pagePosition)
        case .video:
            let container = preferMP4 ? "mp4" : "mkv"
            var sort: [String] = []
            if let maxHeight { sort.append("res:\(maxHeight)") }
            if preferMP4 { sort += ["vcodec:h264", "acodec:aac", "ext:mp4:m4a"] }
            return MediaVariant(id: "playlist-video", kind: .sitePage, url: entryURL, height: maxHeight,
                                outputExtension: container, label: maxHeight.map { "Up to \($0)p" } ?? "Best",
                                pageURL: entryURL, formatSelector: "bv+ba/b/bv", fallbackSelector: "bv+ba/b/bv",
                                mux: .ffmpeg, audioOnly: false, mergeFormat: container, playlistIndex: pagePosition,
                                remuxVideo: container, formatSort: sort.isEmpty ? nil : sort.joined(separator: ","))
        }
    }

    /// The address a playlist item is saved under. Videos that share their page's address get
    /// "#item-N", so each stays a download of its own (duplicates are found by address); the
    /// engine drops the fragment and uses the position instead.
    nonisolated static func playlistItemAddress(_ entry: SitePlaylistEntry) -> URL {
        guard let position = entry.pagePosition,
              var parts = URLComponents(url: entry.url, resolvingAgainstBaseURL: false) else { return entry.url }
        parts.fragment = "item-\(position)"
        return parts.url ?? entry.url
    }

    /// "<NN> - <title>.<ext>", numbered by playlist position (2 or 3 digits).
    nonisolated static func playlistFileName(entry: SitePlaylistEntry, count: Int, ext: String) -> String {
        let width = max(2, String(max(count, entry.index)).count)
        let number = String(repeating: "0", count: max(0, width - String(entry.index).count)) + String(entry.index)
        let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return FilenameSanitizer.sanitizeTitle("\(number) - \(title.isEmpty ? "Video" : title).\(ext)",
                                               fallback: "\(number).\(ext)")
    }

    /// Folder for the playlist: the form's folder, the category's own folder, or the download
    /// folder (plus the category when "organize by category" is on); then the playlist's name.
    func playlistFolder(title: String, categoryID: Int64) -> String? {
        let options = candidate.siteOptions
        let general = model.settings.general
        var base = general.defaultDownloadDirectory.isEmpty ? AppPaths.defaultDownloadsDirectory.path : general.defaultDownloadDirectory
        if let chosen = options?.destinationDirectory, !chosen.isEmpty {
            base = chosen
        } else if let category = model.categories.first(where: { $0.id == (options?.categoryID ?? categoryID) }) {
            if let custom = category.directory?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
                base = (custom as NSString).expandingTildeInPath
            } else if general.organizeByCategory {
                base = (base as NSString).appendingPathComponent(FilenameSanitizer.sanitize(category.name, fallback: "Others"))
            }
        }
        guard playlistUseFolder else { return base }
        let folder = FilenameSanitizer.sanitizeTitle(title, fallback: "Playlist")
        return (base as NSString).appendingPathComponent(folder)
    }

    func makePlaylistRequests(info: SitePlaylistInfo, entries: [SitePlaylistEntry]) -> [NewDownloadRequest] {
        let prefs = model.settings.siteVideo
        let options = candidate.siteOptions ?? SiteDownloadOptions()
        let categoryID = options.categoryID ?? (playlistMode == .audio ? CategoryClassifier.musicID : CategoryClassifier.videosID)
        let folder = playlistFolder(title: info.title, categoryID: categoryID)
        return entries.compactMap { entry in
            let variant = Self.playlistVariant(entryURL: entry.url, mode: playlistMode, maxHeight: playlistQuality.maxHeight,
                                               audioFormat: playlistAudioFormat, preferMP4: prefs.preferCompatibleMP4,
                                               pagePosition: entry.pagePosition)
            guard let json = try? JSONEncoder().encode(variant), let text = String(data: json, encoding: .utf8) else { return nil }
            return NewDownloadRequest(url: Self.playlistItemAddress(entry), kind: .site, source: .media,
                                      fileName: Self.playlistFileName(entry: entry, count: info.entries.count, ext: variant.outputExtension),
                                      destinationDirectory: folder, categoryID: categoryID,
                                      queueID: options.queueID, priority: options.priority,
                                      speedLimit: options.speedLimit, startImmediately: options.startImmediately,
                                      allowDuplicate: false, mediaVariantJSON: text)
        }
    }

    /// Adds the chosen videos (duplicates of downloads already in the list are skipped). Returns
    /// true when the sheet should close.
    func downloadPlaylist() async -> Bool {
        guard let info = playlistInfo, !isSubmitting else { return false }
        let entries = selectedPlaylistEntries
        guard !entries.isEmpty else { return false }
        isSubmitting = true
        defer { isSubmitting = false }
        let requests = makePlaylistRequests(info: info, entries: entries)
        do {
            let items = try await model.services.downloads.addBatch(requests)
            for item in items { model.downloads.insertIfAbsent(item) }
            let (title, message, style) = BatchAddViewModel.summary(requested: requests.count, added: items.count)
            model.coordinator.inform(title, message, style: style)
            return true
        } catch {
            model.coordinator.report(error, context: "Download playlist")
            return false
        }
    }
}
