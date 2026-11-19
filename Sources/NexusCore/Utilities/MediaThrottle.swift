import Foundation

/// Speed limits for segmented (HLS/DASH) downloads (B33). The engine sets `consume` around a
/// media download; segment fetchers report each finished segment's size through it, which waits
/// as long as the download's limiters require. Child tasks inherit the value.
public enum MediaThrottle {
    @TaskLocal public static var consume: (@Sendable (Int) async throws -> Void)?
    /// N1: true while the Mac has a usable network. Segment fetchers wait (without spending
    /// retries) while this returns false. Nil means "assume online".
    @TaskLocal public static var isOnline: (@Sendable () -> Bool)?

    /// Waits while offline. Returns true if it had to wait.
    @discardableResult
    public static func waitWhileOffline() async throws -> Bool {
        guard let online = isOnline, !online() else { return false }
        while !online() {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return true
    }
}
