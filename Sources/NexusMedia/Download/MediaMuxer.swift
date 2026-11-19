import AVFoundation
import Foundation
import NexusCore

/// Combines a video-only file and an audio-only file into one container.
public protocol MediaMuxing: Sendable {
    /// Writes a file at `outputURL` containing the video track of `videoURL` and the audio track
    /// of `audioURL`. Must honor task cancellation.
    func mux(videoURL: URL, audioURL: URL, outputURL: URL) async throws
}

/// AVFoundation muxer: `AVMutableComposition` + `AVAssetExportSession` with the passthrough preset
/// (no re-encoding). Inputs may be regular or fragmented MP4/M4A (or any format AVFoundation reads).
/// Cancelling the calling task calls `cancelExport()` on the running export session.
public struct MediaMuxer: MediaMuxing {
    public init() {}

    public func mux(videoURL: URL, audioURL: URL, outputURL: URL) async throws {
        try Task.checkCancellation()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        let composition = AVMutableComposition()
        do {
            guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
                throw NexusError.unsupported("no video track in \(videoURL.lastPathComponent)")
            }
            guard let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
                throw NexusError.unsupported("no audio track in \(audioURL.lastPathComponent)")
            }
            let videoRange = try await videoTrack.load(.timeRange)
            let audioRange = try await audioTrack.load(.timeRange)
            let transform = try await videoTrack.load(.preferredTransform)

            guard let compVideo = composition.addMutableTrack(withMediaType: .video,
                                                              preferredTrackID: kCMPersistentTrackID_Invalid),
                  let compAudio = composition.addMutableTrack(withMediaType: .audio,
                                                              preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw NexusError.unsupported("cannot create composition tracks")
            }
            try compVideo.insertTimeRange(videoRange, of: videoTrack, at: .zero)
            compVideo.preferredTransform = transform
            try compAudio.insertTimeRange(audioRange, of: audioTrack, at: .zero)
        } catch let error as NexusError {
            throw error
        } catch {
            if error is CancellationError { throw error }
            throw NexusError.unsupported("cannot read media for muxing: \(error.localizedDescription)")
        }
        try Task.checkCancellation()

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw NexusError.unsupported("passthrough export is not available for these tracks")
        }
        let fileType = Self.fileType(for: outputURL)
        let fm = FileManager.default
        if fm.fileExists(atPath: outputURL.path) { try fm.removeItem(at: outputURL) }
        session.outputURL = outputURL
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true

        let box = ExportSessionBox(session: session)
        do {
            try await withTaskCancellationHandler {
                try await box.run()
            } onCancel: {
                box.cancel()
            }
        } catch {
            try? fm.removeItem(at: outputURL)
            throw error
        }
        if Task.isCancelled {
            try? fm.removeItem(at: outputURL)
            throw CancellationError()
        }
    }

    static func fileType(for url: URL) -> AVFileType {
        switch url.pathExtension.lowercased() {
        case "mov": return .mov
        case "m4v": return .m4v
        case "m4a": return .m4a
        default: return .mp4
        }
    }
}

/// Wraps the (non-Sendable) export session so that `cancelExport()` can be called from the task
/// cancellation handler. `AVAssetExportSession.cancelExport()` is documented as thread-safe and the
/// session is otherwise only touched by `run()`.
private final class ExportSessionBox: @unchecked Sendable {
    private let session: AVAssetExportSession

    init(session: AVAssetExportSession) { self.session = session }

    func cancel() { session.cancelExport() }

    func run() async throws {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        switch session.status {
        case .completed:
            return
        case .cancelled:
            throw CancellationError()
        default:
            let reason = session.error?.localizedDescription ?? "unknown error"
            throw NexusError.unsupported("muxing failed: \(reason)")
        }
    }
}
