import Foundation

/// Exponential backoff with full jitter.
public struct RetryPolicy: Sendable, Hashable {
    public static let retryableHTTPStatusCodes: Set<Int> = [408, 425, 429, 500, 502, 503, 504]

    public var maxAttempts: Int
    public var baseDelay: TimeInterval
    public var maxDelay: TimeInterval
    public var multiplier: Double
    /// 0 = no jitter, 1 = full jitter.
    public var jitter: Double

    public init(maxAttempts: Int = 5, baseDelay: TimeInterval = 2, maxDelay: TimeInterval = 60,
                multiplier: Double = 2, jitter: Double = 0.5) {
        self.maxAttempts = max(0, maxAttempts)
        self.baseDelay = max(0, baseDelay)
        self.maxDelay = max(baseDelay, maxDelay)
        self.multiplier = max(1, multiplier)
        self.jitter = min(1, max(0, jitter))
    }

    public static let `default` = RetryPolicy()
    public static let none = RetryPolicy(maxAttempts: 0)

    /// Whether another attempt should be made after `attempt` failures (1-based) with `error`.
    public func shouldRetry(attempt: Int, error: any Error) -> Bool {
        guard attempt <= maxAttempts else { return false }
        return NexusError.wrap(error).isRetryable
    }

    /// Delay before retry number `attempt` (1-based). `random` in 0..<1 is injectable for tests.
    public func delay(forAttempt attempt: Int, random: Double = Double.random(in: 0..<1),
                      retryAfter: TimeInterval? = nil) -> TimeInterval {
        if let ra = retryAfter, ra >= 0 { return min(maxDelay, ra) }
        let exp = baseDelay * pow(multiplier, Double(max(0, attempt - 1)))
        let capped = min(maxDelay, exp)
        let jitterAmount = capped * jitter * random
        return max(0, capped - jitterAmount)
    }

    /// Parses an HTTP `Retry-After` header (delta-seconds or HTTP-date).
    public static func parseRetryAfter(_ value: String?, now: Date = Date()) -> TimeInterval? {
        guard let v = value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let secs = TimeInterval(v) { return max(0, secs) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let d = f.date(from: v) { return max(0, d.timeIntervalSince(now)) }
        return nil
    }
}
