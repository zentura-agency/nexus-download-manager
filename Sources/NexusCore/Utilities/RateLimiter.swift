import Foundation

/// Token-bucket bandwidth limiter shared by connections.
///
/// `consume(_:)` suspends the caller until enough tokens are available. A limit of
/// `0` (or nil) disables limiting. Limits can be changed at any time; waiting callers
/// observe the new rate on their next refill.
public actor RateLimiter {
    private var bytesPerSecond: Int64
    private var tokens: Double
    private var lastRefill: TimeInterval
    /// Burst capacity in seconds of traffic.
    private let burstSeconds: Double

    public init(bytesPerSecond: Int64 = 0, burstSeconds: Double = 0.5) {
        self.bytesPerSecond = max(0, bytesPerSecond)
        self.burstSeconds = max(0.05, burstSeconds)
        self.tokens = Double(max(0, bytesPerSecond)) * max(0.05, burstSeconds)
        self.lastRefill = MonotonicClock.now()
    }

    public var limit: Int64 { bytesPerSecond }
    public var isUnlimited: Bool { bytesPerSecond <= 0 }

    public func setLimit(_ newLimit: Int64?) {
        let l = max(0, newLimit ?? 0)
        guard l != bytesPerSecond else { return }
        refill()
        bytesPerSecond = l
        tokens = min(tokens, capacity)
    }

    private var capacity: Double { max(Double(bytesPerSecond) * burstSeconds, 16 * 1024) }

    private func refill() {
        let now = MonotonicClock.now()
        let elapsed = max(0, now - lastRefill)
        lastRefill = now
        guard bytesPerSecond > 0 else { return }
        tokens = min(capacity, tokens + elapsed * Double(bytesPerSecond))
    }

    /// Waits until `bytes` may be transferred. Throws `CancellationError` if the task is cancelled.
    public func consume(_ bytes: Int) async throws {
        guard bytes > 0 else { return }
        var needed = Double(bytes)
        while true {
            try Task.checkCancellation()
            guard bytesPerSecond > 0 else { return }
            refill()
            if tokens >= needed {
                tokens -= needed
                return
            }
            // Take what is available and wait for the rest (allows chunks > capacity).
            if tokens > 0 {
                needed -= tokens
                tokens = 0
            }
            let waitSeconds = min(1.0, needed / Double(bytesPerSecond))
            try await Task.sleep(nanoseconds: UInt64(max(0.001, waitSeconds) * 1_000_000_000))
        }
    }
}

/// Applies several limiters in sequence (e.g. per-download then global).
public struct RateLimiterChain: Sendable {
    public let limiters: [RateLimiter]
    public init(_ limiters: [RateLimiter]) { self.limiters = limiters }
    public func consume(_ bytes: Int) async throws {
        for l in limiters { try await l.consume(bytes) }
    }
}
