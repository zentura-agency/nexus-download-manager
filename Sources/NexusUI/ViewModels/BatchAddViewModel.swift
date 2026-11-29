import Foundation
import Observation
import NexusCore

/// State of the Batch Add sheet (one URL per line, `[01-10]` range expansion).
@MainActor @Observable
final class BatchAddViewModel {
    let model: AppModel
    var text: String
    var destination: String
    var destinationEdited = false
    var queueID: Int64?
    var startNow = true
    var isSubmitting = false
    var submitError: String?
    /// Links the user unticked (by address).
    var excluded: Set<String> = []
    /// "Find Files on This Page": the page the links came from, and its state.
    var grabbedPage: URL?
    var grabState: GrabState = .idle
    /// Put the files in a folder named after the page ("Season 01").
    var useSubfolder = false
    var subfolderName = ""
    /// The user confirmed adding links the safety check warned about.
    var riskConfirmed = false
    var askRiskConfirmation = false

    enum GrabState: Equatable {
        case idle
        case grabbing
        case done(Int)
        case failed(String)
    }

    /// Maximum URLs one batch may produce.
    static let maxURLs = 5_000

    init(model: AppModel, text: String) {
        self.model = model
        self.text = text
        let configured = model.settings.general.defaultDownloadDirectory
        self.destination = configured.isEmpty ? AppPaths.defaultDownloadsDirectory.path : configured
    }

    /// Parsed preview: valid URLs (after range expansion) and invalid lines.
    var preview: (urls: [URL], invalid: [String]) {
        URLValidator.parseBatch(text, maxExpansion: Self.maxURLs)
    }

    /// The links that will be added (ticked ones).
    var selectedURLs: [URL] {
        preview.urls.filter { !excluded.contains($0.absoluteString) }
    }

    var canSubmit: Bool {
        let p = preview
        let selected = selectedURLs.count
        return selected > 0 && p.urls.count <= Self.maxURLs && !isSubmitting
    }

    func isSelected(_ url: URL) -> Bool { !excluded.contains(url.absoluteString) }

    func toggle(_ url: URL) {
        let key = url.absoluteString
        if excluded.contains(key) { excluded.remove(key) } else { excluded.insert(key) }
    }

    func selectAll(_ on: Bool) {
        excluded = on ? [] : Set(preview.urls.map(\.absoluteString))
    }

    /// File types in the list with their counts, most frequent first ("mp4": 9, "srt": 9).
    var typeCounts: [(ext: String, count: Int)] {
        var counts: [String: Int] = [:]
        for url in preview.urls { counts[PageLinkExtractor.fileExtension(of: url).isEmpty ? "other" : PageLinkExtractor.fileExtension(of: url), default: 0] += 1 }
        return counts.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.ext < $1.ext }
    }

    /// Ticks or unticks every link of one file type.
    func setType(_ ext: String, selected on: Bool) {
        for url in preview.urls where (PageLinkExtractor.fileExtension(of: url).isEmpty ? "other" : PageLinkExtractor.fileExtension(of: url)) == ext {
            if on { excluded.remove(url.absoluteString) } else { excluded.insert(url.absoluteString) }
        }
    }

    func isTypeSelected(_ ext: String) -> Bool {
        preview.urls.contains { (PageLinkExtractor.fileExtension(of: $0).isEmpty ? "other" : PageLinkExtractor.fileExtension(of: $0)) == ext && isSelected($0) }
    }

    /// One address that is a web page (not a file): Nexus can list its file links, or read its
    /// videos with the site engine.
    var singlePage: URL? {
        let p = preview
        guard p.urls.count == 1, grabbedPage == nil, let url = p.urls.first,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), !PageLinkExtractor.isFileLink(url) else { return nil }
        return url
    }

    /// The single address is a video or playlist page on a named site.
    var singleSitePage: URL? {
        guard preview.urls.count == 1, let url = preview.urls.first else { return nil }
        return SitePageClassifier.classify(url)?.canonicalURL ?? SitePageClassifier.playlist(url)?.canonicalURL
    }

    /// "Find Files on This Page": reads the page and lists its file links instead of the address.
    func grabLinks() async {
        guard let page = singlePage, let grabber = model.services.linkGrabber else { return }
        grabState = .grabbing
        do {
            let (finalURL, links) = try await grabber.fileLinks(onPage: page)
            guard !links.isEmpty else {
                grabState = .failed("No file links on this page. If its list is drawn by JavaScript, use \u{201C}Download links on this page\u{201D} in the Nexus browser extension instead.")
                return
            }
            grabbedPage = finalURL
            excluded = []
            text = links.map(\.absoluteString).joined(separator: "\n")
            subfolderName = PageLinkExtractor.folderName(for: finalURL)
            useSubfolder = true
            grabState = .done(links.count)
        } catch {
            grabState = .failed(NexusError.wrap(error).errorDescription ?? error.localizedDescription)
        }
    }

    /// Folder for the files: the chosen one (or the default), plus the page's name when asked.
    var targetDirectory: String? {
        let sub = subfolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard useSubfolder, !sub.isEmpty else { return destinationEdited ? destination : nil }
        return (destination as NSString).appendingPathComponent(FilenameSanitizer.sanitizeTitle(sub, fallback: "Links"))
    }

    func makeRequests() -> [NewDownloadRequest] {
        let directory = targetDirectory
        return selectedURLs.map { url in
            let (clean, user, pass) = URLValidator.extractCredentials(url)
            return NewDownloadRequest(url: clean, kind: clean.scheme?.lowercased() == "ftp" ? .ftp : .http,
                                      source: .batch, destinationDirectory: directory,
                                      queueID: queueID, username: user, password: pass,
                                      referrer: grabbedPage,
                                      startImmediately: startNow,
                                      allowDuplicate: !model.settings.downloads.detectDuplicates)
        }
    }

    /// Adds all URLs. Returns true when the sheet should close.
    /// Selected links the safety check warns about (programs from new sites, http, IP addresses…).
    var riskyLinks: [(url: URL, assessment: SafetyAssessment)] {
        selectedURLs.compactMap { url in
            let a = model.safetyAssessment(for: url, fileName: nil)
            return a.level == .warning ? (url, a) : nil
        }
    }

    func submit() async -> Bool {
        guard canSubmit else { return false }
        if !riskConfirmed, !riskyLinks.isEmpty {
            askRiskConfirmation = true
            return false
        }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let requests = makeRequests()
            let items = try await model.services.downloads.addBatch(requests)
            for item in items { model.downloads.insertIfAbsent(item) }
            let (title, message, style) = Self.summary(requested: requests.count, added: items.count)
            model.coordinator.inform(title, message, style: style)
            return true
        } catch {
            submitError = NexusError.wrap(error).errorDescription
            model.coordinator.report(error, context: "Batch add")
            return false
        }
    }

    /// Banner text after a batch add. Links the engine rejected (HTTP error, unreachable host…)
    /// are never reported as added (B16).
    nonisolated static func summary(requested: Int, added: Int) -> (String, String, BannerMessage.Style) {
        let plural: (Int) -> String = { $0 == 1 ? "" : "s" }
        let skipped = max(0, requested - added)
        if skipped == 0 { return ("Batch added", "\(added) download\(plural(added)) added.", .success) }
        return ("Some links weren't added",
                "\(added) of \(requested) download\(plural(requested)) added. \(skipped) link\(plural(skipped)) failed — "
                    + "the server returned an error or couldn't be reached.", .error)
    }

    func chooseDestination() async {
        guard let url = await SystemActions.chooseDirectory(title: "Choose Download Folder", startingAt: destination) else { return }
        destination = url.path
        destinationEdited = true
    }
}
