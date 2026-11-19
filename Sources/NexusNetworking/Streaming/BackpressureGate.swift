import Foundation

/// Buffering limits for a ``ByteChunkStream``.
///
/// The producer is paused (URLSession task suspended / FTP socket reads stopped) *before* the
/// buffered byte count can exceed ``highWaterMark`` and resumed once the consumer has drained the
/// buffer down to ``lowWaterMark``. Because data that is already in flight still arrives after a
/// pause request, the gate pauses early: as soon as ``inFlightChunks`` more chunks of the largest
/// size seen so far — or the largest post-pause overshoot observed on the stream, whichever is
/// bigger — would cross the high-water mark.
///
/// HTTP caveat: `URLSessionTask.suspend()` takes effect asynchronously, and URLSession reads the
/// socket in gulps of up to the kernel receive buffer (4 MiB on macOS). The data in flight after a
/// pause request is therefore roughly *link speed × suspend latency*: a few hundred KiB on real
/// networks, but several MiB on loopback at memory speed. Keep ``highWaterMark`` at several MiB
/// for HTTP streams.
public struct StreamBufferLimits: Sendable, Hashable {
    public var highWaterMark: Int
    public var lowWaterMark: Int
    /// Number of maximal chunks assumed to still arrive after a pause request.
    public var inFlightChunks: Int

    public init(highWaterMark: Int = 8 << 20, lowWaterMark: Int = 2 << 20, inFlightChunks: Int = 2) {
        self.highWaterMark = max(64 << 10, highWaterMark)
        self.lowWaterMark = min(max(0, lowWaterMark), self.highWaterMark / 2)
        self.inFlightChunks = max(1, inFlightChunks)
    }

    public static let `default` = StreamBufferLimits()
}

/// Point-in-time buffer statistics (exposed for diagnostics and tests).
public struct StreamBufferMetrics: Sendable, Hashable {
    /// Bytes delivered by the producer and not yet taken by the consumer.
    public var bufferedBytes: Int
    /// Highest ``bufferedBytes`` observed.
    public var maxBufferedBytes: Int
    /// How many times the producer was paused.
    public var pauseCount: Int
    /// Total bytes produced.
    public var totalBytes: Int64
    /// Largest single chunk produced.
    public var largestChunk: Int
    /// Most bytes that still arrived during one pause (data already in flight when pausing).
    public var maxBytesAfterPause: Int
    public var limits: StreamBufferLimits
}

/// Thread-safe byte accounting and pause/resume decisions between one producer and one consumer.
///
/// Decisions are made under a lock; the resulting pause/resume calls are issued strictly
/// alternating and in decision order on a private serial queue. `URLSessionTask.suspend()` and
/// `resume()` are reference counted, so calls issued from different threads (delegate queue vs.
/// consumer) that take effect out of order would otherwise leave a task running while the gate
/// believes it is paused, or suspended forever.
final class BackpressureGate: @unchecked Sendable {
    private let lock = NSLock()
    private let control = DispatchQueue(label: "com.nexusdm.backpressure")
    let limits: StreamBufferLimits
    private var buffered = 0
    private var maxBuffered = 0
    private var pauseCount = 0
    private var total: Int64 = 0
    private var largestChunk = 0
    private var paused = false
    private var bytesWhilePaused = 0
    private var maxOvershoot = 0
    private var terminated = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var pauseHandler: (@Sendable () -> Void)?
    private var resumeHandler: (@Sendable () -> Void)?

    init(limits: StreamBufferLimits) {
        self.limits = limits
    }

    /// Installs callbacks used to pause/resume a push-based producer (URLSession).
    func setHandlers(pause: @escaping @Sendable () -> Void, resume: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        pauseHandler = pause
        resumeHandler = resume
    }

    /// Records `count` produced bytes; pauses the producer when the buffer is about to exceed
    /// the high-water mark.
    func didProduce(_ count: Int) {
        lock.lock()
        defer { lock.unlock() }
        buffered += count
        total += Int64(count)
        largestChunk = max(largestChunk, count)
        maxBuffered = max(maxBuffered, buffered)
        guard !terminated else { return }
        if paused {
            bytesWhilePaused += count
            maxOvershoot = max(maxOvershoot, bytesWhilePaused)
            return
        }
        // Headroom for data still in flight after a pause request: the larger of the configured
        // chunk allowance and the worst overshoot actually observed on this stream.
        let headroom = max(largestChunk * limits.inFlightChunks, maxOvershoot)
        if buffered + headroom > limits.highWaterMark {
            paused = true
            bytesWhilePaused = 0
            pauseCount += 1
            issue(pauseHandler)
        }
    }

    /// Records `count` consumed bytes; resumes the producer at the low-water mark.
    func didConsume(_ count: Int) {
        lock.lock()
        defer { lock.unlock() }
        buffered = max(0, buffered - count)
        if paused, buffered <= limits.lowWaterMark {
            paused = false
            issue(resumeHandler)
            let w = waiters
            waiters.removeAll()
            for c in w { c.resume() }
        }
    }

    /// For pull-based producers (FTP): suspends while the gate is paused.
    func waitWhilePaused() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.lock()
            if paused && !terminated {
                waiters.append(cont)
                lock.unlock()
            } else {
                lock.unlock()
                cont.resume()
            }
        }
    }

    /// Ends the gate: releases waiters and stops issuing pause/resume calls.
    func terminate() {
        lock.lock()
        defer { lock.unlock() }
        terminated = true
        paused = false
        let w = waiters
        waiters.removeAll()
        pauseHandler = nil
        resumeHandler = nil
        for c in w { c.resume() }
    }

    var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }

    var metrics: StreamBufferMetrics {
        lock.lock()
        defer { lock.unlock() }
        return StreamBufferMetrics(bufferedBytes: buffered, maxBufferedBytes: maxBuffered, pauseCount: pauseCount,
                                   totalBytes: total, largestChunk: largestChunk,
                                   maxBytesAfterPause: maxOvershoot, limits: limits)
    }

    /// Must be called with the lock held; FIFO on the control queue preserves decision order.
    private func issue(_ handler: (@Sendable () -> Void)?) {
        guard let handler else { return }
        control.async(execute: handler)
    }
}
