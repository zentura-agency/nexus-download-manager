import Foundation

/// Speed limits for segmented (HLS/DASH) downloads (B33). The engine sets `consume` around a
/// media download; segment fetchers report each finished segment's size through it, which waits
/// as long as the download's limiters require. Child tasks inherit the value.
public enum MediaThrottle {
    @TaskLocal public static var consume: (@Sendable (Int) async throws -> Void)?
}
