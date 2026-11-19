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

    var canSubmit: Bool {
        let p = preview
        return !p.urls.isEmpty && p.urls.count <= Self.maxURLs && !isSubmitting
    }

    func makeRequests() -> [NewDownloadRequest] {
        preview.urls.map { url in
            let (clean, user, pass) = URLValidator.extractCredentials(url)
            return NewDownloadRequest(url: clean, kind: clean.scheme?.lowercased() == "ftp" ? .ftp : .http,
                                      source: .batch, destinationDirectory: destinationEdited ? destination : nil,
                                      queueID: queueID, username: user, password: pass,
                                      startImmediately: startNow,
                                      allowDuplicate: !model.settings.downloads.detectDuplicates)
        }
    }

    /// Adds all URLs. Returns true when the sheet should close.
    func submit() async -> Bool {
        guard canSubmit else { return false }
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
