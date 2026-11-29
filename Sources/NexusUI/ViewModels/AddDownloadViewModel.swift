import Foundation
import Observation
import NexusCore

/// State of the Add Download sheet: URL entry with clipboard detection, probing, options and
/// duplicate handling.
@MainActor @Observable
final class AddDownloadViewModel {
    enum ProbeState: Equatable {
        case idle
        case probing
        case done(RemoteResourceInfo)
        case failed(String)
    }

    let model: AppModel
    var urlText: String
    var referrer: URL?
    var fileName: String
    var destination: String
    /// Whether the user picked a folder (otherwise the engine applies "organize by category").
    var destinationEdited = false
    /// nil = automatic (classified by file name).
    var categoryID: Int64?
    /// nil = default queue.
    var queueID: Int64?
    var priority: DownloadPriority = .normal
    var connections: Int
    var speedLimitText = ""
    var expectedSHA256 = ""
    var username = ""
    var password = ""
    var startNow = true
    var probeState: ProbeState = .idle
    /// Set by `submit` for a video site page; the sheet opens the picker after it closes.
    var pendingSitePage: SitePageMatch?
    /// The page the picker opens once this form is closed: a video page, a playlist, or (after
    /// "Find Videos on This Page") a page on any other site.
    var pendingSiteURL: URL?
    /// A watch address that also names a playlist: download the whole playlist instead.
    var wholePlaylist = false
    /// The form's choices that carry over to that site download (folder, queue, limit, Start now…).
    var pendingSiteOptions: SiteDownloadOptions?
    /// Set when the engine reports a duplicate; the sheet then offers "Add anyway".
    var duplicateMessage: String?
    var submitError: String?
    var isSubmitting = false
    /// The user confirmed a download the safety check warned about.
    var riskConfirmed = false
    /// Shows the "Download anyway?" question.
    var askRiskConfirmation = false
    /// URL found on the clipboard when the sheet opened empty.
    var clipboardURL: String?
    /// Browser-capture context carried into the request.
    let capturedHeaders: [HTTPHeader]
    let capturedCookies: String?
    let source: DownloadSource
    let probeOnOpen: Bool
    private let initialURLText: String
    let forceAllowDuplicate: Bool

    init(model: AppModel, prefill: AddDownloadPrefill) {
        self.model = model
        self.capturedHeaders = prefill.headers
        self.capturedCookies = prefill.cookies
        self.source = prefill.source
        self.probeOnOpen = prefill.probeOnOpen
        self.initialURLText = prefill.url
        self.forceAllowDuplicate = prefill.allowDuplicate
        self.urlText = prefill.url
        self.referrer = prefill.referrer
        self.fileName = prefill.fileName ?? ""
        let configured = model.settings.general.defaultDownloadDirectory
        self.destination = configured.isEmpty ? AppPaths.defaultDownloadsDirectory.path : configured
        self.connections = model.settings.downloads.connectionsPerDownload
        if !prefill.url.isEmpty { applyURLDerivedDefaults() }
    }

    // MARK: Validation (pure)

    /// Validates the form inputs; returns user-facing problems (empty when valid).
    nonisolated static func validationProblems(urlText: String, expectedSHA256: String, speedLimitText: String) -> [String] {
        var problems: [String] = []
        var isSitePage = false
        do {
            let url = try URLValidator.validateDownloadURL(urlText)
            isSitePage = SitePageClassifier.classify(url) != nil || SitePageClassifier.playlist(url) != nil
            if let site = SitePageClassifier.siteWithoutSingleVideo(url), SitePageClassifier.playlist(url) == nil {
                problems.append(Self.notASingleVideoMessage(site))
            }
        } catch {
            problems.append(Self.addressMessage(URLValidator.addressProblem(for: error, input: urlText)))
        }
        // A site video is saved as the site engine delivers it, so a checksum doesn't apply.
        let sha = expectedSHA256.trimmingCharacters(in: .whitespaces)
        if !isSitePage, !sha.isEmpty, !isValidSHA256(sha) {
            problems.append("SHA-256 must be 64 hexadecimal characters.")
        }
        let limit = speedLimitText.trimmingCharacters(in: .whitespaces)
        if !limit.isEmpty, Formatting.parseByteCount(limit) == nil {
            problems.append("Speed limit must look like “500 KB” or “2 MB”.")
        }
        return problems
    }

    nonisolated static func isValidSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy(\.isHexDigit)
    }

    /// What the form says about an address the validator turned down: what is wrong, in plain words,
    /// and what to do instead.
    nonisolated static func addressMessage(_ problem: URLValidator.AddressProblem) -> String {
        switch problem {
        case .empty:
            return "Type or paste a web address, like https://example.com/file.zip."
        case .tooLong:
            return "That address is too long. Check that you pasted only one address."
        case .magnetLink:
            return "That's a magnet link. Use File → Add Magnet Link instead."
        case .otherLinkType(let scheme):
            return "Nexus can't download “\(scheme):” links. Use an address that starts with https://, http:// or ftp://."
        case .badPort:
            return "The port in this address must be a number from 1 to 65535."
        case .missingScheme:
            return "Add https:// (or http://) at the start of the address."
        case .severalAddresses:
            return "That's more than one address. Use File → Batch Download (⌘B) to add several at once."
        case .hiddenCharacters:
            return "The address contains invisible characters. Type it again, or copy it once more."
        case .notAnAddress:
            return "That doesn't look like a web address. Check it, or paste one like https://example.com/file.zip."
        }
    }

    /// Shown for a supported site's page that isn't one video (channel, profile, playlist, home).
    nonisolated static func notASingleVideoMessage(_ site: SiteKind) -> String {
        // What Nexus can open on each site: YouTube lists playlists and channels, Dailymotion playlists;
        // on Facebook only videos and reels open, not posts (SitePageClassifier.facebook).
        let open: String
        switch site {
        case .youtube: open = "Open the video, playlist or channel itself and copy its address."
        case .dailymotion: open = "Open the video or playlist itself and copy its address."
        case .facebook: open = "Open the video or reel itself and copy its address."
        default: open = "Open the video or post itself and copy its address."
        }
        return "This \(site.displayName) address isn't a video or a playlist (for example a search, profile or home page). " + open
    }

    var problems: [String] {
        Self.validationProblems(urlText: urlText, expectedSHA256: expectedSHA256, speedLimitText: speedLimitText)
    }

    var canSubmit: Bool { problems.isEmpty && !isSubmitting }

    /// K5: Return in the URL field submits when the URL came from a browser and is unchanged.
    /// (A Return typed as the pop-up appears is ignored by `PromptPanel` itself.)
    var returnSubmitsFromURLField: Bool { probeOnOpen && urlText == initialURLText && canSubmit }
    var isProbing: Bool { probeState == .probing }

    /// Category the engine will pick when `categoryID` is automatic.
    var automaticCategory: DownloadCategory? {
        let name = fileName.isEmpty ? (parsedURL.flatMap { FilenameSanitizer.fileName(from: $0) } ?? "") : fileName
        let id = CategoryClassifier.classify(fileName: name, categories: model.categories)
        return model.category(id)
    }

    var parsedURL: URL? { try? URLValidator.validateDownloadURL(urlText) }

    // MARK: Actions

    /// Offers a download URL found on the clipboard when the field is empty.
    func detectClipboard() {
        guard urlText.trimmingCharacters(in: .whitespaces).isEmpty,
              let text = SystemActions.pasteboardString()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.contains("\n"),
              (try? URLValidator.validateDownloadURL(text)) != nil else { return }
        clipboardURL = text
    }

    func useClipboardURL() {
        guard let url = clipboardURL else { return }
        urlText = url
        clipboardURL = nil
        applyURLDerivedDefaults()
    }

    /// Fills file name and credentials from the URL.
    func applyURLDerivedDefaults() {
        guard let url = parsedURL else { return }
        let (_, user, pass) = URLValidator.extractCredentials(url)
        if username.isEmpty, let user { username = user }
        if password.isEmpty, let pass { password = pass }
        if fileName.isEmpty, let name = FilenameSanitizer.fileName(from: url) { fileName = name }
    }

    /// The URL is a page on a supported video site: Download opens the quality picker instead.
    /// Classifies the validated URL, so an address typed without "https://" (youtu.be/…) counts too.
    var sitePage: SitePageMatch? {
        parsedURL.flatMap { SitePageClassifier.classify($0) }
    }

    /// A playlist or channel address (or a watch address naming a playlist).
    var sitePlaylist: SitePlaylistMatch? {
        parsedURL.flatMap { SitePageClassifier.playlist($0) }
    }

    /// Download opens the playlist chooser: a playlist address, or "whole playlist" was chosen.
    var opensPlaylist: Bool {
        sitePlaylist != nil && (sitePage == nil || wholePlaylist)
    }

    /// Download opens the quality picker (a video page) or the playlist chooser (a playlist or
    /// channel address). The site engine reads the page and names the files, so Probe, the file
    /// name, connections, a checksum and credentials don't apply.
    var opensSitePicker: Bool {
        sitePage != nil || sitePlaylist != nil
    }

    /// The File name row's text when the site names the files; nil when the user can type a name.
    var fileNameNote: String? {
        if opensPlaylist { return "Named after each video" }
        return sitePage != nil ? "Named after the video" : nil
    }

    /// The Category picker's automatic choice. Site videos go to Videos, or Music for audio.
    var automaticCategoryLabel: String {
        opensSitePicker ? "Automatic (Videos or Music)" : "Automatic (\(automaticCategory?.name ?? "Others"))"
    }

    /// Probe asks the server about a file; a video page or playlist would only return its HTML.
    var canProbe: Bool {
        parsedURL != nil && !isProbing && !opensSitePicker
    }

    /// Probe's tooltip: what it does, or why it is off.
    var probeHelp: String {
        if opensPlaylist { return "Playlists are read by the site engine: Download lists their videos" }
        if sitePage != nil { return "Video pages are read by the site engine: Download shows the qualities and sizes" }
        return "Ask the server for the size, file name and resume support"
    }

    /// A page on any other site: "Find Videos on This Page" lets the site engine read it. Not a link
    /// to a known type of file (Setup.dmg, tool.zip, movie.mp4), which Download saves as it is. A page
    /// whose name has a dot (article.v2) keeps the button, and so does a stream playlist (.m3u8, .mpd):
    /// Download would save only its short text, while the site engine fetches the video.
    var webPage: SitePageMatch? {
        guard let url = parsedURL, !PageLinkExtractor.isKnownFileLink(url) else { return nil }
        return SitePageClassifier.webPage(url)
    }

    /// "Find Videos on This Page": closes this form; the picker reads the page with the site engine.
    func findVideosOnPage() -> Bool {
        guard canSubmit, let page = webPage else { return false }
        pendingSiteURL = page.canonicalURL
        pendingSiteOptions = siteOptions
        return true
    }

    /// The form's choices that apply to a site video (the file is named after the video, and the
    /// site engine decides connections; a checksum and credentials don't apply).
    var siteOptions: SiteDownloadOptions {
        let limit = speedLimitText.trimmingCharacters(in: .whitespaces)
        return SiteDownloadOptions(
            destinationDirectory: destinationEdited ? destination : nil,
            categoryID: categoryID, queueID: queueID, priority: priority,
            speedLimit: limit.isEmpty ? nil : Formatting.parseByteCount(limit).flatMap { $0 > 0 ? $0 : nil },
            startImmediately: startNow)
    }

    /// HEAD/GET probe for size, name and resumability (not for video pages or playlists, which are
    /// read by the site engine).
    func probe() async {
        guard let url = parsedURL, !opensSitePicker else { return }
        let clean = URLValidator.extractCredentials(url).0
        probeState = .probing
        do {
            let info = try await model.services.downloads.probe(url: clean, headers: requestHeaders)
            probeState = .done(info)
            if let suggested = info.suggestedFileName, !suggested.isEmpty {
                fileName = FilenameSanitizer.ensureExtension(FilenameSanitizer.sanitize(suggested), mimeType: info.mimeType)
            } else if fileName.isEmpty {
                fileName = FilenameSanitizer.ensureExtension(FilenameSanitizer.fileName(from: info.finalURL) ?? FilenameSanitizer.fallbackName,
                                                             mimeType: info.mimeType)
            }
        } catch {
            let message = NexusError.wrap(error).errorDescription ?? error.localizedDescription
            probeState = .failed(message)
            NexusLog.ui.error("Probe failed for \(URLValidator.redacted(clean), privacy: .private): \(message, privacy: .public)")
        }
    }

    private var requestHeaders: [HTTPHeader] {
        var headers = capturedHeaders.filter { $0.name.lowercased() != "referer" }
        if let referrer { headers.append(HTTPHeader(name: "Referer", value: referrer.absoluteString)) }
        return headers
    }

    /// User-Agent forwarded by the browser (servers sometimes require the browser's own).
    private var capturedUserAgent: String? {
        capturedHeaders.first { $0.name.lowercased() == "user-agent" }?.value
    }

    /// Builds the engine request from the form.
    func makeRequest(allowDuplicate: Bool) throws -> NewDownloadRequest {
        let url = try URLValidator.validateDownloadURL(urlText)
        let (clean, _, _) = URLValidator.extractCredentials(url)
        let name = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = speedLimitText.trimmingCharacters(in: .whitespaces)
        let sha = expectedSHA256.trimmingCharacters(in: .whitespaces).lowercased()
        let kind: DownloadKind = clean.scheme?.lowercased() == "ftp" ? .ftp : .http
        return NewDownloadRequest(
            url: clean, kind: kind, source: source,
            fileName: name.isEmpty ? nil : FilenameSanitizer.sanitize(name),
            destinationDirectory: destinationEdited ? destination : nil,
            categoryID: categoryID, queueID: queueID, priority: priority,
            maxConnections: min(32, max(1, connections)),
            headers: requestHeaders,
            cookies: capturedCookies,
            username: username.isEmpty ? nil : username,
            password: password.isEmpty ? nil : password,
            referrer: referrer,
            userAgent: capturedUserAgent,
            expectedSHA256: sha.isEmpty ? nil : sha,
            speedLimit: limit.isEmpty ? nil : Formatting.parseByteCount(limit).flatMap { $0 > 0 ? $0 : nil },
            startImmediately: startNow,
            allowDuplicate: allowDuplicate)
    }

    /// The pre-download safety check (programs and archives from new sites, http, IP addresses,
    /// disguised names). Video site pages and playlists are media, not checked here.
    var safety: SafetyAssessment {
        guard let url = parsedURL, !opensSitePicker else { return .clear }
        let name = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.safetyAssessment(for: url, fileName: name.isEmpty ? nil : name)
    }

    /// "Trust <site>": no more warnings for it.
    func trustSite(_ site: String) async {
        await model.trustSite(site)
    }

    /// Adds the download. Returns true when the sheet should close.
    func submit(allowDuplicate: Bool = false) async -> Bool {
        guard canSubmit else { return false }
        if !opensPlaylist, sitePage == nil, safety.level == .warning, !riskConfirmed {
            // A program from a new site (or http, an IP address, a disguised name): ask first.
            askRiskConfirmation = true
            return false
        }
        if opensPlaylist, let list = sitePlaylist {
            // The playlist chooser, with the folder, queue, priority, limit and Start now chosen here.
            pendingSiteURL = list.canonicalURL
            pendingSiteOptions = siteOptions
            return true
        }
        if let match = sitePage {
            // Closes this form; the sheet opens the quality picker once it is gone, with the
            // folder, queue, priority, speed limit and Start now chosen here.
            pendingSitePage = match
            pendingSiteURL = match.canonicalURL
            pendingSiteOptions = siteOptions
            return true
        }
        isSubmitting = true
        defer { isSubmitting = false }
        submitError = nil
        do {
            let request = try makeRequest(allowDuplicate: allowDuplicate || forceAllowDuplicate
                                          || !model.settings.downloads.detectDuplicates)
            let item = try await model.services.downloads.add(request)
            model.downloads.insertIfAbsent(item)
            duplicateMessage = nil
            return true
        } catch let error as NexusError {
            if case .duplicate(let what) = error {
                duplicateMessage = "This URL was already added (\(what))."
            } else {
                submitError = error.errorDescription
                model.coordinator.report(error, context: "Add download")
            }
            return false
        } catch {
            submitError = error.localizedDescription
            model.coordinator.report(error, context: "Add download")
            return false
        }
    }

    func chooseDestination() async {
        guard let url = await SystemActions.chooseDirectory(title: "Choose Download Folder", startingAt: destination) else { return }
        destination = url.path
        destinationEdited = true
    }
}
