import Foundation
import NexusCore
import os
@testable import NexusMedia

/// Muxer double that records its inputs and writes a marker file (or fails on demand).
final class RecordingMuxer: MediaMuxing {
    struct Call: Sendable {
        var video: Data
        var audio: Data
        var videoName: String
        var audioName: String
    }

    private let calls = OSAllocatedUnfairLock<[Call]>(initialState: [])
    let failure: NexusError?
    static let marker = Data("MUXED".utf8)

    init(failure: NexusError? = nil) { self.failure = failure }

    var recorded: [Call] { calls.withLock { $0 } }

    func mux(videoURL: URL, audioURL: URL, outputURL: URL) async throws {
        let call = Call(video: try Data(contentsOf: videoURL), audio: try Data(contentsOf: audioURL),
                        videoName: videoURL.lastPathComponent, audioName: audioURL.lastPathComponent)
        calls.withLock { $0.append(call) }
        if let failure { throw failure }
        try Self.marker.write(to: outputURL)
    }
}

enum MediaTestItems {
    static func item(kind: DownloadKind, url: URL, variant: MediaVariant?, directory: URL,
                     fileName: String = "Show.ts", referrer: URL? = nil) throws -> DownloadItem {
        let json = try variant.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        return DownloadItem(kind: kind, source: .media, url: url, referrer: referrer, fileName: fileName,
                            destinationDirectory: directory.path, mediaVariantJSON: json)
    }

    /// Deterministic payload for segment `i` of a track.
    static func payload(_ track: String, _ i: Int, size: Int = 300) -> Data {
        var d = Data("[\(track)\(i)]".utf8)
        while d.count < size { d.append(UInt8(truncatingIfNeeded: i &* 31 &+ d.count)) }
        return d
    }
}

/// True when `error` represents task cancellation.
func isCancellation(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    if case NexusError.cancelled = error { return true }
    return false
}
