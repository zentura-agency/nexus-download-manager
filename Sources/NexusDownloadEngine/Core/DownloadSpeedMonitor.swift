import Foundation
import NexusCore

/// Tracks per-download and global throughput from cumulative byte counters sampled by the
/// engine's progress ticker (no per-chunk bookkeeping on the hot path).
struct DownloadSpeedMonitor {
    private var meters: [UUID: SpeedMeter] = [:]
    private var lastCounts: [UUID: Int64] = [:]
    private var global = SpeedMeter(window: 5, smoothing: 0.3)

    /// Records the latest cumulative byte count for `id` and returns its current rate (bytes/s).
    mutating func sample(id: UUID, downloaded: Int64, at now: TimeInterval) -> Double {
        let previous = lastCounts[id] ?? downloaded
        let delta = max(0, downloaded - previous)
        lastCounts[id] = downloaded
        var meter = meters[id] ?? SpeedMeter(window: 5, smoothing: 0.3)
        meter.record(bytes: delta, at: now)
        global.record(bytes: delta, at: now)
        let rate = meter.rate(at: now)
        meters[id] = meter
        return rate
    }

    mutating func globalRate(at now: TimeInterval) -> Double { global.rate(at: now) }

    /// Forget a download (paused, completed, removed). Its next sample restarts from zero speed.
    mutating func reset(_ id: UUID) {
        meters[id] = nil
        lastCounts[id] = nil
    }
}
