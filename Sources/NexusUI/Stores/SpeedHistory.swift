import Foundation
import Observation

/// One throughput sample (bytes/second) for the network activity charts.
struct SpeedSample: Identifiable, Hashable, Sendable {
    /// Monotonically increasing sequence number (stable chart identity).
    var id: Int
    var time: Date
    var download: Double
    var upload: Double
}

/// Fixed-capacity ring of speed samples (default: the last 120 seconds at 1 Hz).
struct SpeedSampleBuffer: Hashable, Sendable {
    let capacity: Int
    private(set) var samples: [SpeedSample] = []
    private var nextID = 0

    init(capacity: Int = 120) {
        self.capacity = max(1, capacity)
    }

    /// Appends a sample, dropping the oldest when full.
    mutating func append(download: Double, upload: Double, at time: Date) {
        samples.append(SpeedSample(id: nextID, time: time,
                                   download: max(0, download.isFinite ? download : 0),
                                   upload: max(0, upload.isFinite ? upload : 0)))
        nextID += 1
        if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
    }

    var peak: Double { samples.reduce(0) { max($0, max($1.download, $1.upload)) } }
}

/// Observable global network activity history, sampled once per second by ``AppModel``.
@MainActor @Observable
final class SpeedHistory {
    private(set) var buffer: SpeedSampleBuffer

    init(capacity: Int = 120) {
        buffer = SpeedSampleBuffer(capacity: capacity)
    }

    var samples: [SpeedSample] { buffer.samples }

    func append(download: Double, upload: Double, at time: Date = Date()) {
        buffer.append(download: download, upload: upload, at: time)
    }
}
