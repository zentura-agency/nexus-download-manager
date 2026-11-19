import Foundation
import NexusCore

/// Safety limits applied to untrusted manifests and segment lists.
public enum MediaLimits {
    /// Maximum size of an HLS playlist or DASH MPD that is fetched and parsed (5 MiB).
    public static let maxManifestBytes = 5 * 1024 * 1024
    /// Maximum number of media segments per track. Larger manifests are rejected.
    public static let maxSegments = 50_000
    /// Default number of segments downloaded in parallel.
    public static let defaultSegmentConcurrency = 4
    /// Upper bound for the parallel segment downloads a handler accepts.
    public static let maxSegmentConcurrency = 16
    /// Maximum number of XML elements accepted in a DASH MPD.
    public static let maxXMLElements = 500_000
    /// Maximum number of variant streams accepted in an HLS master playlist.
    public static let maxVariantStreams = 1_000
}

extension RetryPolicy {
    /// Retry policy used for individual media segments (short, bounded backoff).
    public static let mediaSegments = RetryPolicy(maxAttempts: 3, baseDelay: 1, maxDelay: 10, multiplier: 2, jitter: 0.5)
}
