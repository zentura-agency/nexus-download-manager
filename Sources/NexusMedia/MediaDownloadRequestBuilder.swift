import Foundation
import NexusCore

/// Turns a detected ``NexusCore/MediaCandidate`` plus the variant the user picked into a
/// ``NexusCore/NewDownloadRequest`` for the download engine (used by the UI).
public enum MediaDownloadRequestBuilder {
    /// Maximum title length (in characters) kept in generated file names.
    static let maxTitleLength = 150

    /// Builds the request.
    ///
    /// - kind: `.hls` / `.dash` for streams, `.http` for direct files.
    /// - url: the variant URL (HLS media playlist, DASH MPD or direct file).
    /// - fileName: `"<title> [<height>p].<ext>"` (no resolution suffix for audio-only variants),
    ///   sanitized with ``NexusCore/FilenameSanitizer``.
    /// - referrer: the page URL; source: `.media`; `mediaVariantJSON`: the JSON-encoded variant.
    /// - categoryID: the given category, or the built-in Videos/Music category for the file name.
    ///
    /// Sensitive headers (cookies, authorization) are removed from `headers`; pass cookies through
    /// the engine's Keychain-backed `cookies` field instead.
    public static func makeRequest(candidate: MediaCandidate, variant: MediaVariant,
                                   destinationDirectory: String? = nil, categoryID: Int64? = nil,
                                   headers: [HTTPHeader] = [], startImmediately: Bool = true) throws -> NewDownloadRequest {
        try MediaURLPolicy.validateNetworkURL(variant.url)
        let kind: DownloadKind
        switch variant.kind {
        case .hls: kind = .hls
        case .dash: kind = .dash
        case .directVideo, .directAudio: kind = .http
        case .sitePage: kind = .site
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json: String
        do {
            json = String(decoding: try encoder.encode(variant), as: UTF8.self)
        } catch {
            throw NexusError.invalidArgument("cannot encode media variant: \(error.localizedDescription)")
        }
        let name = fileName(title: MediaTitle.clean(candidate.pageTitle, pageURL: candidate.pageURL),
                            variant: variant, candidateURL: candidate.url)
        return NewDownloadRequest(
            url: variant.url, kind: kind, source: .media, fileName: name,
            destinationDirectory: destinationDirectory,
            categoryID: categoryID ?? CategoryClassifier.classify(fileName: name),
            headers: headers.filter { !$0.isSensitive },
            referrer: candidate.pageURL, startImmediately: startImmediately, mediaVariantJSON: json)
    }

    /// `"<title> [<height>p].<ext>"`, falling back to the media URL's file name (without extension)
    /// and then to `"media"` when there is no usable title.
    public static func fileName(title: String?, variant: MediaVariant, candidateURL: URL) -> String {
        // Path separators inside a title are content, not structure: keep the text around them.
        var base = (title ?? "")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        if base.isEmpty, let fromURL = FilenameSanitizer.fileName(from: candidateURL) {
            base = (fromURL as NSString).deletingPathExtension
        }
        if base.count > maxTitleLength { base = String(base.prefix(maxTitleLength)) }
        let ext = FilenameSanitizer.sanitize(variant.outputExtension.lowercased(), fallback: "mp4")
        var suffix = "." + ext
        if variant.kind != .directAudio, let label = variant.resolutionLabel, !base.contains("[\(label)]") {
            suffix = " [\(label)]" + suffix
        }
        // Keep the resolution suffix and extension intact within the 255-byte name limit.
        while !base.isEmpty, base.utf8.count + suffix.utf8.count > FilenameSanitizer.maxUTF8Length {
            base.removeLast()
        }
        base = base.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "media" }
        return FilenameSanitizer.sanitize(base + suffix, fallback: "media.\(ext)")
    }
}
