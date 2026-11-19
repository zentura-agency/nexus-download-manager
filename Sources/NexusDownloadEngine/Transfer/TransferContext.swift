import Foundation
import NexusCore
import NexusNetworking

/// Immutable inputs for one HTTP transfer run.
struct TransferContext: Sendable {
    let downloadID: UUID
    /// URL to request (the validated final URL after redirects when known).
    let url: URL
    let headers: [HTTPHeader]
    let cookies: String?
    let credentials: HTTPCredentials?
    let userAgent: String?
    let referrer: URL?
    /// Validators captured when the download first started; every response must match them.
    let identity: ResourceIdentity
    /// Use HTTP Range requests (server proved range support with a 206).
    let ranged: Bool
    let totalBytes: Int64?
    let maxConnections: Int
    /// Grow the number of connections only while throughput keeps improving.
    let adaptive: Bool
    let minimumSegmentSize: Int64
    let retryPolicy: RetryPolicy
    let timeout: TimeInterval

    /// `If-Range` value: strong ETag, else Last-Modified.
    var ifRange: String? {
        HTTPResponseValidator.ifRangeValidator(etag: identity.etag, lastModified: identity.lastModified)
    }
}

/// Internal control-flow signals of a transfer.
enum TransferSignal: Error, Sendable {
    /// A ranged request was answered with `200` (full body): the server ignores Range.
    case rangeIgnored
    /// The worker gave its connection back so a waiting download can start (B27). Not an error:
    /// the segment keeps its progress and resumes later with a range request.
    case yielded
}

/// Events produced by the coordinator's task group.
enum WorkerEvent: Sendable {
    case finished(Int)
    case tick
}

/// Point-in-time progress of a coordinator (read by the engine's ticker).
struct TransferProgress: Sendable {
    var downloaded: Int64
    var activeConnections: Int
    var segments: [SegmentProgress]
    var retries: Int
}
