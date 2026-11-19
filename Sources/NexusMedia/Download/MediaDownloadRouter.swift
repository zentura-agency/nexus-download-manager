import Foundation
import NexusCore

/// Dispatches media downloads to the first handler that can handle the item's kind.
/// Lets the composition root hand a single ``NexusCore/MediaDownloadHandling`` to the engine.
public struct MediaDownloadRouter: MediaDownloadHandling {
    private let handlers: [any MediaDownloadHandling]

    public init(handlers: [any MediaDownloadHandling]) {
        self.handlers = handlers
    }

    /// Standard HLS + DASH routing sharing one fetcher and muxer.
    public init(fetcher: any HTTPFetching, muxer: any MediaMuxing = MediaMuxer(),
                maxConcurrentSegments: Int = MediaLimits.defaultSegmentConcurrency) {
        self.handlers = [
            HLSDownloadHandler(fetcher: fetcher, muxer: muxer, maxConcurrentSegments: maxConcurrentSegments),
            DASHDownloadHandler(fetcher: fetcher, muxer: muxer, maxConcurrentSegments: maxConcurrentSegments),
        ]
    }

    public func canHandle(_ kind: DownloadKind) -> Bool {
        handlers.contains { $0.canHandle(kind) }
    }

    public func download(item: DownloadItem, headers: [HTTPHeader], workingDirectory: URL, outputURL: URL,
                         progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        guard let handler = handlers.first(where: { $0.canHandle(item.kind) }) else {
            throw NexusError.unsupported("no media handler for \(item.kind.rawValue) downloads")
        }
        try await handler.download(item: item, headers: headers, workingDirectory: workingDirectory,
                                   outputURL: outputURL, progress: progress)
    }
}
