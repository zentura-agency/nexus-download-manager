import Foundation
import NexusCore

/// Helpers shared by the HLS and DASH download handlers.
enum MediaDownloadSupport {
    /// Decodes the variant stored in `item.mediaVariantJSON` (nil when absent).
    static func variant(of item: DownloadItem) throws -> MediaVariant? {
        guard let json = item.mediaVariantJSON, !json.isEmpty else { return nil }
        do {
            return try JSONDecoder().decode(MediaVariant.self, from: Data(json.utf8))
        } catch {
            throw NexusError.invalidArgument("corrupt media variant description: \(error.localizedDescription)")
        }
    }

    /// Request headers for manifests and segments: the caller's headers plus `Referer` when the
    /// download has a referrer and no explicit Referer header.
    static func requestHeaders(_ headers: [HTTPHeader], referrer: URL?) -> [HTTPHeader] {
        var result = headers.filter { $0.name.lowercased() != "range" }
        if let referrer, !result.contains(where: { $0.name.lowercased() == "referer" }) {
            result.append(HTTPHeader(name: "Referer", value: referrer.absoluteString))
        }
        return result
    }

    /// Size estimate from bitrate × duration (bits → bytes).
    static func estimatedBytes(bandwidth: Int?, duration: Double?) -> Int64? {
        guard let bw = bandwidth, bw > 0, let d = duration, d > 0 else { return nil }
        let bytes = Double(bw) * d / 8
        guard bytes.isFinite, bytes < Double(Int64.max) else { return nil }
        return Int64(bytes)
    }

    /// Ensures the directory that will receive the output exists.
    static func ensureParentDirectory(of url: URL) throws {
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw NexusError.fileSystem("Cannot create \(dir.path): \(error.localizedDescription)")
        }
    }

    /// Moves separately downloaded tracks next to `outputURL` as `<name>.video.<ext>` and
    /// `<name>.audio.<ext>` (never overwriting existing files) and returns the error to surface.
    static func keepSeparateTracks(video: URL, videoExtension: String, audio: URL, audioExtension: String,
                                   outputURL: URL, reason: any Error) -> NexusError {
        let dir = outputURL.deletingLastPathComponent()
        let base = outputURL.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        func place(_ source: URL, suffix: String) -> String? {
            let wanted = FilenameSanitizer.sanitize("\(base).\(suffix)")
            let name = FilenameSanitizer.uniqueName(wanted) { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
            do {
                try fm.moveItem(at: source, to: dir.appendingPathComponent(name))
                return name
            } catch {
                NexusLog.media.error("Cannot keep separate track: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        let videoName = place(video, suffix: "video.\(videoExtension)")
        let audioName = place(audio, suffix: "audio.\(audioExtension)")
        let why = (reason as? NexusError)?.errorDescription ?? reason.localizedDescription
        guard let videoName, let audioName else {
            return .fileSystem("Combining video and audio failed (\(why)) and the separate tracks could not be saved.")
        }
        return .unsupported("Combining video and audio failed (\(why)). The separate tracks were saved as "
            + "“\(videoName)” and “\(audioName)” in \(dir.path).")
    }
}
