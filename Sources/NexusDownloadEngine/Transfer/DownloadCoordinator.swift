import Foundation
import NexusCore
import NexusNetworking
import NexusFileSystem

/// Runs one multi-connection (or single-connection) HTTP transfer.
///
/// Ownership and safety:
/// - The coordinator owns the authoritative segment table. Each segment has at most one worker.
/// - A worker *claims* a byte span before writing it (`claim`), writes it with `pwrite`
///   through ``SparseFileWriter`` at the exact offset, then *commits* it (`commit`).
///   Claims are clamped to the segment's current end, so when dynamic splitting shrinks a
///   running segment, bytes beyond the new end are discarded and that worker stops. Two
///   workers can therefore never write the same byte.
/// - `segments[i].downloaded` only counts committed (written) bytes. Persisted progress is
///   always backed by data on disk.
///
/// Adaptive concurrency (when enabled): start with `min(maxConnections, 4)` workers and every
/// 3 s compare throughput with the previous interval. Add one worker while throughput improves
/// by at least 10 %; stop adding on a plateau; never add after the server answered 429/503 or
/// reset connections (`backoff`).
actor DownloadCoordinator {
    private let context: TransferContext
    private let client: HTTPClient
    private let writer: SparseFileWriter
    private let budget: ConnectionBudget
    private let limiter: RateLimiterChain
    private let isOnline: @Sendable () -> Bool

    private var segments: [DownloadSegment]
    private var claimed: [Int: Int64] = [:]
    private var active: Set<Int> = []
    private var nextIndex: Int
    private var targetConnections: Int
    /// One fair-share yield at a time (B27).
    private var yieldInFlight = false
    private var backoff = false
    private var retryAfter: [Int: TimeInterval] = [:]
    private var retries = 0
    private var lastTickBytes: Int64 = 0
    private var lastTickRate: Double = 0
    private var plateaus = 0

    static let tickInterval: TimeInterval = 3

    init(context: TransferContext, client: HTTPClient, writer: SparseFileWriter, segments: [DownloadSegment],
         budget: ConnectionBudget, limiter: RateLimiterChain, isOnline: @escaping @Sendable () -> Bool) {
        self.context = context
        self.client = client
        self.writer = writer
        self.budget = budget
        self.limiter = limiter
        self.isOnline = isOnline
        self.segments = segments
        self.nextIndex = (segments.map(\.index).max() ?? -1) + 1
        let maxC = max(1, context.maxConnections)
        self.targetConnections = context.ranged ? (context.adaptive ? min(maxC, 4) : maxC) : 1
    }

    // MARK: Public surface

    /// Downloads every remaining byte. Returns the final segment table.
    /// Throws `CancellationError` when cancelled (progress is kept), ``TransferSignal/rangeIgnored``
    /// when the server ignores Range, or the transfer's fatal ``NexusError``.
    func run() async throws -> [DownloadSegment] {
        if segments.isEmpty { segments = plan() }
        // Split segments get fresh indices after every planned/persisted one.
        nextIndex = (segments.map(\.index).max() ?? -1) + 1
        for s in segments { claimed[s.index] = s.nextOffset }
        lastTickBytes = downloadedBytes
        if isComplete { return segments }

        await budget.join(context.downloadID)
        defer { let budget = self.budget, id = context.downloadID; Task { await budget.leave(id) } }
        try await withThrowingTaskGroup(of: WorkerEvent.self) { group in
            try await budget.acquire()
            guard let first = nextIdleSegment() else {
                await budget.release()
                return
            }
            launch(first, in: &group)
            await fill(&group)
            let wantsTicks = context.ranged && context.adaptive && targetConnections < context.maxConnections
            if wantsTicks { addTick(&group) }

            while let event = try await group.next() {
                switch event {
                case .finished(let index):
                    active.remove(index)
                    yieldInFlight = false
                case .tick:
                    evaluateThroughput()
                    if !isComplete && targetConnections < context.maxConnections && !backoff { addTick(&group) }
                }
                if isComplete {
                    group.cancelAll()
                    break
                }
                await fill(&group)
                if active.isEmpty, !isComplete, let idx = nextIdleSegment() {
                    // No slot could be taken opportunistically: wait for one so the download never stalls.
                    try await budget.acquire()
                    launch(idx, in: &group)
                }
            }
        }
        guard isComplete else {
            try Task.checkCancellation()
            throw NexusError.network("transfer ended before all bytes were received", retryable: true)
        }
        return segments
    }

    /// Committed segment table (safe to persist).
    func currentSegments() -> [DownloadSegment] { segments }

    func progress() -> TransferProgress {
        TransferProgress(
            downloaded: downloadedBytes,
            activeConnections: active.count,
            segments: segments.map {
                SegmentProgress(index: $0.index, start: $0.start, end: $0.end,
                                downloaded: min($0.downloaded, max(0, $0.length)), isActive: active.contains($0.index))
            },
            retries: retries)
    }

    var downloadedBytes: Int64 { SegmentPlanner.downloadedBytes(segments) }
    var isComplete: Bool { segments.allSatisfy(\.isComplete) }
    var segmentCount: Int { segments.count }

    // MARK: Planning & scheduling

    private func plan() -> [DownloadSegment] {
        let id = context.downloadID
        guard let total = context.totalBytes else {
            // Unknown length: one open-ended stream; the real end is fixed when the body ends.
            return [DownloadSegment(downloadID: id, index: 0, start: 0, end: Int64.max - 1)]
        }
        if total == 0 { return [] }
        if context.ranged {
            let ranges = SegmentPlanner.plan(totalSize: total, connections: max(1, context.maxConnections),
                                             minimumSegmentSize: context.minimumSegmentSize)
            return SegmentPlanner.segments(for: id, ranges: ranges)
        }
        return [DownloadSegment(downloadID: id, index: 0, start: 0, end: total - 1)]
    }

    private func nextIdleSegment() -> Int? {
        segments.first { !$0.isComplete && !active.contains($0.index) }?.index
    }

    private func launch(_ index: Int, in group: inout ThrowingTaskGroup<WorkerEvent, any Error>) {
        active.insert(index)
        let budget = self.budget
        group.addTask { [self] in
            do {
                try await self.runWorker(index: index)
            } catch {
                await budget.release()
                throw error
            }
            await budget.release()
            return .finished(index)
        }
    }

    private func addTick(_ group: inout ThrowingTaskGroup<WorkerEvent, any Error>) {
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(Self.tickInterval * 1_000_000_000))
            return .tick
        }
    }

    /// Starts workers up to the current target: idle segments first, then dynamic splits.
    private func fill(_ group: inout ThrowingTaskGroup<WorkerEvent, any Error>) async {
        let share = await budget.fairShare
        while active.count < min(targetConnections, max(1, share)) || active.isEmpty, !isComplete {
            if let idle = nextIdleSegment() {
                guard await budget.tryAcquire() else { return }
                // The table may have changed while awaiting the budget actor.
                guard segments.contains(where: { $0.index == idle && !$0.isComplete }), !active.contains(idle) else {
                    await budget.release()
                    continue
                }
                launch(idle, in: &group)
            } else if context.ranged, let candidate = splitCandidate() {
                guard await budget.tryAcquire() else { return }
                guard let newIndex = applySplit(candidate) else {
                    await budget.release()
                    return
                }
                launch(newIndex, in: &group)
            } else {
                return
            }
        }
    }

    private func splitCandidate() -> (position: Int, newEnd: Int64, newRange: ByteRange)? {
        // Compute on claimed offsets so in-flight writes are never split.
        let view = segments.map { s -> DownloadSegment in
            var c = s
            c.downloaded = max(s.downloaded, (claimed[s.index] ?? s.nextOffset) - s.start)
            return c
        }
        return SegmentPlanner.splitCandidate(segments: view, activeIndices: active,
                                             minimumRemaining: max(64 * 1024, context.minimumSegmentSize / 2))
    }

    private func applySplit(_ c: (position: Int, newEnd: Int64, newRange: ByteRange)) -> Int? {
        guard c.position < segments.count else { return nil }
        let claimedOffset = claimed[segments[c.position].index] ?? segments[c.position].nextOffset
        guard c.newEnd >= claimedOffset - 1, c.newRange.start == c.newEnd + 1,
              c.newRange.end == segments[c.position].end else { return nil }
        segments[c.position].end = c.newEnd
        let index = nextIndex
        nextIndex += 1
        let seg = DownloadSegment(downloadID: context.downloadID, index: index,
                                  start: c.newRange.start, end: c.newRange.end)
        segments.append(seg)
        claimed[index] = seg.start
        NexusLog.download.debug("split segment → new segment \(index) [\(seg.start)-\(seg.end)]")
        return index
    }

    private func evaluateThroughput() {
        let bytes = downloadedBytes
        let rate = Double(bytes - lastTickBytes) / Self.tickInterval
        lastTickBytes = bytes
        defer { lastTickRate = rate }
        guard !backoff, targetConnections < context.maxConnections else { return }
        if lastTickRate == 0 || rate >= lastTickRate * 1.10 {
            targetConnections += 1
            plateaus = 0
        } else {
            plateaus += 1
        }
    }

    // MARK: Worker bookkeeping (actor-isolated, called by workers)

    private func position(of index: Int) -> Int? { segments.firstIndex { $0.index == index } }

    /// Starts (or restarts) a request for a segment; returns the byte range still needed.
    fileprivate func beginRequest(_ index: Int) -> ByteRange? {
        guard let p = position(of: index) else { return nil }
        if !context.ranged {
            // Without range support a reconnect must start over from byte 0.
            segments[p].downloaded = 0
        }
        claimed[index] = segments[p].nextOffset
        return segments[p].remainingRange
    }

    fileprivate func claim(_ index: Int, count: Int) -> (offset: Int64, allowed: Int) {
        guard let p = position(of: index) else { return (0, 0) }
        let offset = claimed[index] ?? segments[p].nextOffset
        let room = segments[p].end - offset + 1
        let allowed = Int(max(0, min(Int64(count), room)))
        claimed[index] = offset + Int64(allowed)
        return (offset, allowed)
    }

    fileprivate func commit(_ index: Int, bytes: Int) {
        guard let p = position(of: index) else { return }
        segments[p].downloaded += Int64(bytes)
    }

    /// Fair share (B27): a download with two or more connections gives one back while another
    /// download is waiting for its first slot. Downloads with a single connection never yield.
    fileprivate func shouldYield() async -> Bool {
        guard context.ranged, !yieldInFlight, active.count > 1 else { return false }
        // B35: also give back connections above the fair share while the pool is crowded.
        let share = await budget.fairShare
        let free = await budget.available
        let waiting = await budget.hasWaiters
        let overShare = active.count > share && free == 0
        guard overShare || waiting else { return false }
        yieldInFlight = true
        targetConnections = max(1, min(targetConnections, active.count - 1))
        return true
    }

    fileprivate func segmentNextOffset(_ index: Int) -> Int64 {
        guard let p = position(of: index) else { return 0 }
        return segments[p].nextOffset
    }

    fileprivate func segmentComplete(_ index: Int) -> Bool {
        guard let p = position(of: index) else { return true }
        return segments[p].isComplete
    }

    /// Fixes the end of an open-ended (unknown length) segment when its body ends.
    fileprivate func finishOpenEnded(_ index: Int) {
        guard let p = position(of: index), context.totalBytes == nil else { return }
        segments[p].end = segments[p].start + segments[p].downloaded - 1
    }

    fileprivate func noteFailure(_ index: Int, error: NexusError, retryAfter value: TimeInterval?) {
        retries += 1
        if let value { retryAfter[index] = value }
        switch error {
        case .httpStatus(429), .httpStatus(503):
            backoff = true
            targetConnections = max(1, min(targetConnections, active.count - 1))
        case .network:
            if active.count > 2 { backoff = true }
        default:
            break
        }
    }

    fileprivate func takeRetryAfter(_ index: Int) -> TimeInterval? {
        defer { retryAfter[index] = nil }
        return retryAfter[index]
    }

    // MARK: Worker

    private nonisolated func runWorker(index: Int) async throws {
        var attempt = 0
        // Furthest byte this segment has reached. Only progress past it counts as real progress:
        // without range support every reconnect starts at byte 0 again, so re-downloading the same
        // bytes must not reset the retry budget (B22: a server that always cuts the body looped forever).
        var highWater: Int64 = -1
        while true {
            try Task.checkCancellation()
            guard let range = await beginRequest(index) else { return }
            do {
                try await transferOnce(index: index, range: range)
                if await segmentComplete(index) { return }
                throw NexusError.network("connection closed before the segment completed", retryable: true)
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                if case TransferSignal.yielded = error { return }
                if error is TransferSignal { throw error }
                let wrapped = NexusError.wrap(error)
                if case .cancelled = wrapped { throw CancellationError() }
                // Progress since the last failure resets the attempt counter (long downloads on
                // flaky links should not exhaust retries).
                let reached = await segmentNextOffset(index)
                if reached > highWater {
                    if highWater >= 0 { attempt = 0 }
                    highWater = reached
                }
                attempt += 1
                let hint = await takeRetryAfter(index)
                await noteFailure(index, error: wrapped, retryAfter: hint)
                guard context.retryPolicy.shouldRetry(attempt: attempt, error: wrapped) else { throw wrapped }
                NexusLog.download.info("segment \(index) retry \(attempt): \(wrapped.localizedDescription, privacy: .public)")
                while !isOnline() {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
                let delay = context.retryPolicy.delay(forAttempt: attempt, retryAfter: hint)
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    private nonisolated func transferOnce(index: Int, range: ByteRange) async throws {
        let spec = HTTPRequestSpec(
            url: context.url, method: .get, headers: context.headers,
            range: context.ranged ? range : nil,
            ifRange: context.ranged ? context.ifRange : nil,
            timeout: context.timeout, cookies: context.cookies, credentials: context.credentials,
            userAgent: context.userAgent, referrer: context.referrer)
        let stream = client.stream(spec)
        let response = try await stream.response()
        if context.ranged && response.statusCode == 200 {
            stream.cancel()
            // If-Range mismatch also yields 200: distinguish a changed resource from ignored ranges.
            try HTTPResponseValidator.detectChange(
                expected: context.identity,
                etag: HTTPResponseValidator.header("ETag", in: response),
                lastModified: HTTPResponseValidator.header("Last-Modified", in: response))
            throw TransferSignal.rangeIgnored
        }
        if response.statusCode == 429 || response.statusCode == 503 {
            await noteRetryAfter(index, HTTPResponseValidator.retryAfter(response))
        }
        let validated = try HTTPResponseValidator.validate(response, for: spec, expected: context.identity)
        if !context.ranged, let expected = context.totalBytes, let got = validated.totalBytes, got != expected {
            throw NexusError.resourceChanged("size changed from \(expected) to \(got) bytes")
        }
        var nextFairnessCheck = Date().addingTimeInterval(0.5)
        for try await chunk in stream.body {
            if Date() >= nextFairnessCheck {
                nextFairnessCheck = Date().addingTimeInterval(0.5)
                if await shouldYield() {
                    stream.cancel()
                    throw TransferSignal.yielded
                }
            }
            try await limiter.consume(chunk.count)
            let (offset, allowed) = await claim(index, count: chunk.count)
            if allowed > 0 {
                let data = allowed < chunk.count ? Data(chunk.prefix(allowed)) : chunk
                try await writer.write(data, at: offset)
                await commit(index, bytes: allowed)
            }
            if allowed < chunk.count {
                // Reached this segment's (possibly shrunk) end; the rest belongs to another worker.
                stream.cancel()
                return
            }
        }
        await finishOpenEnded(index)
    }

    private func noteRetryAfter(_ index: Int, _ value: TimeInterval?) {
        if let value { retryAfter[index] = value }
    }
}
