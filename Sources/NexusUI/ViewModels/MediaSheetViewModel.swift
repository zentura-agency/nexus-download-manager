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
    }

    let model: AppModel
    let candidate: MediaCandidate
    var state: State = .loading
    var selectedVariantID: String?
    var isSubmitting = false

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
    func load() async {
        state = .loading
        do {
            let found = try await model.services.media.inspect(url: candidate.url, headers: headers)
            let sorted = found.sorted { ($0.height ?? 0, $0.bandwidth ?? 0) > ($1.height ?? 0, $1.bandwidth ?? 0) }
            state = .loaded(sorted)
            selectedVariantID = sorted.first?.id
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
        }
    }

    /// "<title> [<height>p].<ext>" (sanitized); the resolution part is omitted when unknown.
    nonisolated static func fileName(title: String, variant: MediaVariant) -> String {
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = variant.outputExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let resolution = variant.height.map { " [\($0)p]" } ?? ""
        let name = "\(base.isEmpty ? "Media" : base)\(resolution)" + (ext.isEmpty ? "" : ".\(ext)")
        return FilenameSanitizer.sanitize(name, fallback: "media" + (ext.isEmpty ? "" : ".\(ext)"))
    }

    /// Title used for file names: page title, else the URL's file name without extension.
    var title: String {
        if let t = candidate.pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if let name = FilenameSanitizer.fileName(from: candidate.url) { return (name as NSString).deletingPathExtension }
        return "Media"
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
        guard let variant = selectedVariant, !isSubmitting else { return false }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let item = try await model.services.downloads.add(makeRequest(for: variant))
            model.downloads.upsert(item)
            return true
        } catch {
            model.coordinator.report(error, context: "Download media")
            return false
        }
    }
}
