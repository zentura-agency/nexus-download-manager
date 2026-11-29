import Foundation
import Observation
import NexusCore

/// State of the Media sheet: inspects a detected media URL and adds the chosen rendition.
@MainActor @Observable
final class MediaSheetViewModel {
    enum State: Equatable {
        case loading
        case loaded([MediaVariant])
        case protected
        case failed(String)
        /// Site page: the site tools (yt-dlp, Deno, ffmpeg) are not installed yet; shows the consent text.
        case needsInstall
        /// Site page: downloading and verifying the site tools.
        case installing
        /// Site page: GitHub (where yt-dlp and Deno come from) is rate-limiting this network; the
        /// verified install is retried automatically. Nothing is installed without full verification.
        case waitingForGitHub(String)
        /// Site page: the install stopped with an error (not a rate limit); "Try Again" retries it.
        case installFailed(String)
        /// Site page: a playlist, channel or page with several videos; the user picks which.
        case playlist(SitePlaylistInfo)
        /// Site page: qualities read by the site engine.
        case site(SiteMediaInfo)
    }

    let model: AppModel
    let candidate: MediaCandidate
    var state: State = .loading
    var selectedVariantID: String?
    var isSubmitting = false
    // Site pages (see MediaSheetViewModel+Site.swift)
    var siteMode: SiteFormatRow.Mode = .video
    var selectedSiteRowID: String?
    var siteFailureKind: SiteFailureKind?
    /// The user's own browser session was used for this page (only after they allowed it).
    var usedSession = false
    /// The running install (kept so closing the pop-up stops its automatic retries).
    var installTask: Task<Void, Never>?
    /// Wait between install attempts while GitHub is rate-limiting (tests shorten it).
    var installRetryInterval: Duration = .seconds(60)
    // Playlists (see MediaSheetViewModel+Playlist.swift)
    var playlistSelection: Set<String> = []
    var playlistMode: SiteFormatRow.Mode = .video
    var playlistQuality: SiteVideoQuality = .p1080
    var playlistAudioFormat: SiteAudioFormat = .m4a
    var playlistUseFolder = true
    var playlistFilter = ""

    static let protectedMessage = "This media is DRM-protected and can't be downloaded."

    init(model: AppModel, candidate: MediaCandidate) {
        self.model = model
        self.candidate = candidate
    }

    var variants: [MediaVariant] {
        if case .loaded(let v) = state { return v }
        return []
    }

    var selectedVariant: MediaVariant? {
        variants.first { $0.id == selectedVariantID } ?? variants.first
    }

    /// Runs `MediaInspecting.inspect` for the candidate.
    nonisolated static func needsSize(_ v: MediaVariant) -> Bool {
        (v.kind == .directVideo || v.kind == .directAudio) && v.estimatedSizeBytes == nil
    }

    /// Fills missing sizes of direct-file variants (pure apart from the injected probe).
    nonisolated static func fillSizes(_ variants: [MediaVariant], knownSize: Int64?, sourceURL: URL,
                                      probe: @Sendable (URL) async -> Int64?) async -> [MediaVariant] {
        var result = variants
        for i in result.indices where needsSize(result[i]) {
            if result[i].url == sourceURL, let known = knownSize, known > 0 {
                result[i].estimatedSizeBytes = known
            } else if let probed = await probe(result[i].url), probed > 0 {
                result[i].estimatedSizeBytes = probed
            }
        }
        return result
    }

    func load() async {
        if candidate.kind == .sitePage {
            await loadSite()
            return
        }
        state = .loading
        do {
            let found = try await model.services.media.inspect(url: candidate.url, headers: headers)
            var sorted = found.sorted { ($0.height ?? 0, $0.bandwidth ?? 0) > ($1.height ?? 0, $1.bandwidth ?? 0) }
            state = .loaded(sorted)
            selectedVariantID = sorted.first?.id
            // B3: direct files carry no size in their manifest-less variant; use the browser-reported
            // size, else ask the server (HEAD / 1-byte range probe).
            if sorted.contains(where: { Self.needsSize($0) }) {
                sorted = await Self.fillSizes(sorted, knownSize: candidate.sizeBytes, sourceURL: candidate.url) { url in
                    try? await self.model.services.downloads.probe(url: url, headers: self.headers).contentLength
                }
                state = .loaded(sorted)
            }
        } catch let error as NexusError {
            if case .protectedContent = error {
                state = .protected
            } else {
                state = .failed(error.errorDescription ?? "Inspection failed")
                NexusLog.media.error("Media inspection failed for \(URLValidator.redacted(self.candidate.url), privacy: .private)")
            }
        } catch {
            state = .failed(error.localizedDescription)
            NexusLog.media.error("Media inspection failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private var headers: [HTTPHeader] {
        candidate.pageURL.map { [HTTPHeader(name: "Referer", value: $0.absoluteString)] } ?? []
    }

    // MARK: Pure helpers

    /// Engine download kind for a variant.
    nonisolated static func downloadKind(for variant: MediaVariant) -> DownloadKind {
        switch variant.kind {
        case .hls: return .hls
        case .dash: return .dash
        case .directVideo, .directAudio: return .http
        case .sitePage: return .site
        }
    }

    /// "<title> [<height>p].<ext>" (sanitized); the resolution part is omitted when unknown.
    nonisolated static func fileName(title: String, variant: MediaVariant) -> String {
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = variant.outputExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let resolution = variant.height.map { " [\($0)p]" } ?? ""
        let name = "\(base.isEmpty ? "Media" : base)\(resolution)" + (ext.isEmpty ? "" : ".\(ext)")
        return FilenameSanitizer.sanitizeTitle(name, fallback: "media" + (ext.isEmpty ? "" : ".\(ext)"))
    }

    /// Title used for file names: page title, else the URL's file name without extension.
    var title: String {
        if let t = MediaTitle.clean(candidate.pageTitle, pageURL: candidate.pageURL) { return t }
        if let name = FilenameSanitizer.fileName(from: candidate.url) { return (name as NSString).deletingPathExtension }
        return "Media"
    }

    /// The sheet's heading: for a site page, the video's own title once the page has been read,
    /// and "<Site> video" before that (never a URL fragment such as "watch" or the video id).
    var heading: String {
        guard candidate.kind == .sitePage else { return title }
        if let info = siteInfo, let t = MediaTitle.clean(info.title, pageURL: info.pageURL) { return t }
        if let list = playlistInfo { return list.title }
        if let t = MediaTitle.clean(candidate.pageTitle, pageURL: candidate.pageURL) { return t }
        if isPlaylistAddress { return site.map { "\($0.displayName) playlist" } ?? "Playlist" }
        if site == .web, let host = candidate.url.host { return "Video on \(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)" }
        return site.map { "\($0.displayName) video" } ?? "Video"
    }

    /// Engine request for `variant` (mediaVariantJSON = JSON-encoded variant).
    func makeRequest(for variant: MediaVariant) throws -> NewDownloadRequest {
        let json = try JSONEncoder().encode(variant)
        guard let text = String(data: json, encoding: .utf8) else { throw NexusError.invalidArgument("variant encoding") }
        return NewDownloadRequest(url: variant.url, kind: Self.downloadKind(for: variant), source: .media,
                                  fileName: Self.fileName(title: title, variant: variant),
                                  categoryID: variant.kind == .directAudio ? CategoryClassifier.musicID : CategoryClassifier.videosID,
                                  headers: headers, referrer: candidate.pageURL,
                                  allowDuplicate: true, mediaVariantJSON: text)
    }

    /// Adds the selected variant. Returns true when the sheet should close.
    func download() async -> Bool {
        if case .site(let info) = state { return await downloadSite(info) }
        guard let variant = selectedVariant, !isSubmitting else { return false }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let item = try await model.services.downloads.add(makeRequest(for: variant))
            model.downloads.insertIfAbsent(item)
            return true
        } catch {
            model.coordinator.report(error, context: "Download media")
            return false
        }
    }
}
