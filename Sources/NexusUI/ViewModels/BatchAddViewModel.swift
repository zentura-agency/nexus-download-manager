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
            let items = try await model.services.downloads.addBatch(makeRequests())
            for item in items { model.downloads.upsert(item) }
            model.coordinator.inform("Batch added", "\(items.count) download\(items.count == 1 ? "" : "s") added.", style: .success)
            return true
        } catch {
            submitError = NexusError.wrap(error).errorDescription
            model.coordinator.report(error, context: "Batch add")
            return false
        }
    }

    func chooseDestination() async {
        guard let url = await SystemActions.chooseDirectory(title: "Choose Download Folder", startingAt: destination) else { return }
        destination = url.path
        destinationEdited = true
    }
}
