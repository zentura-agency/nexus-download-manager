import Foundation
import NexusCore

/// MIME-type and file-extension based media classification.
public enum MediaClassifier {
    public static let hlsMIMETypes: Set<String> = [
        "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl",
    ]
    public static let dashMIMETypes: Set<String> = ["application/dash+xml", "video/vnd.mpeg.dash.mpd"]
    public static let videoExtensions: Set<String> = ["mp4", "m4v", "webm", "mov", "mkv"]
    public static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "ogg", "opus", "flac", "wav"]

    /// Classifies by MIME type first (ignoring generic types such as `application/octet-stream`),
    /// then by the URL path extension. Returns nil for non-media resources.
    public static func classify(url: URL, mimeType: String?) -> MediaKind? {
        if let kind = classify(mimeType: mimeType) { return kind }
        return classify(pathExtension: url.pathExtension)
    }

    public static func classify(mimeType: String?) -> MediaKind? {
        guard let raw = mimeType else { return nil }
        let mime = raw.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        if hlsMIMETypes.contains(mime) { return .hls }
        if dashMIMETypes.contains(mime) { return .dash }
        if mime.hasPrefix("video/") { return .directVideo }
        if mime.hasPrefix("audio/") { return .directAudio }
        return nil
    }

    public static func classify(pathExtension: String) -> MediaKind? {
        let ext = pathExtension.lowercased()
        if ext == "m3u8" { return .hls }
        if ext == "mpd" { return .dash }
        if videoExtensions.contains(ext) { return .directVideo }
        if audioExtensions.contains(ext) { return .directAudio }
        return nil
    }

    /// Content sniffing for responses whose URL and MIME type are inconclusive.
    static func sniff(_ text: String) -> MediaKind? {
        let head = text.prefix(4096).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if head.hasPrefix("#EXTM3U") { return .hls }
        if head.hasPrefix("<") && head.contains("<MPD") { return .dash }
        return nil
    }
}
