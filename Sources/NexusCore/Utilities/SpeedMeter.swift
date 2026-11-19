import Foundation

/// Sliding-window throughput meter. Value type; owners serialize access (actors).
public struct SpeedMeter: Sendable {
    public let window: TimeInterval
    private var samples: [(time: TimeInterval, bytes: Int64)] = []
    private var smoothed: Double = 0
    /// Exponential smoothing factor applied to the windowed rate (0 = none).
    public let smoothing: Double

    public init(window: TimeInterval = 5, smoothing: Double = 0.3) {
        self.window = max(0.5, window)
        self.smoothing = min(0.95, max(0, smoothing))
    }

    /// Records `bytes` transferred at monotonic time `now` (seconds).
    public mutating func record(bytes: Int64, at now: TimeInterval) {
        samples.append((now, bytes))
        prune(now: now)
    }

    /// Current bytes/second over the window at monotonic time `now`.
    public mutating func rate(at now: TimeInterval) -> Double {
        prune(now: now)
        guard let first = samples.first else {
            smoothed = smoothed * smoothing
            return smoothed < 1 ? 0 : smoothed
        }
        let total = samples.reduce(Int64(0)) { $0 + $1.bytes }
        let span = max(1.0, min(window, now - first.time))
        let raw = Double(total) / span
        smoothed = smoothed == 0 ? raw : smoothing * smoothed + (1 - smoothing) * raw
        return smoothed
    }

    public mutating func reset() {
        samples.removeAll()
        smoothed = 0
    }

    private mutating func prune(now: TimeInterval) {
        let cutoff = now - window
        if let idx = samples.firstIndex(where: { $0.time >= cutoff }) {
            if idx > 0 { samples.removeFirst(idx) }
        } else {
            samples.removeAll()
        }
    }

    /// ETA in seconds for `remaining` bytes at `rate` bytes/s; nil if unknown.
    public static func eta(remaining: Int64?, rate: Double) -> TimeInterval? {
        guard let r = remaining, rate > 1 else { return nil }
        return Double(r) / rate
    }
}

/// Monotonic clock helper (seconds since boot, unaffected by wall-clock changes).
public enum MonotonicClock {
    public static func now() -> TimeInterval {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }
}
