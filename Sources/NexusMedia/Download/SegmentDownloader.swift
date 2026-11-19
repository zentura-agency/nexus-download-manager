import Foundation
import NexusCore

/// Downloads segment jobs into a working directory with bounded concurrency, per-segment retries
/// and resume support.
///
/// Resume: a segment is downloaded to `<name>.part` and atomically renamed to `<name>` only after it
/// completed and validated, so any `<name>` already present in the working directory is complete and
/// is skipped (byte-range segments are additionally checked for the exact length).
struct SegmentDownloader: Sendable {
    let fetcher: any HTTPFetching
    let concurrency: Int
    let retryPolicy: RetryPolicy
    private static let copyChunk = 1 << 20

    init(fetcher: any HTTPFetching, concurrency: Int, retryPolicy: RetryPolicy) {
        self.fetcher = fetcher
        self.concurrency = min(MediaLimits.maxSegmentConcurrency, max(1, concurrency))
        self.retryPolicy = retryPolicy
    }

    func downloadAll(_ jobs: [SegmentJob], headers: [HTTPHeader], into directory: URL,
                     tracker: SegmentProgressTracker) async throws {
        for job in jobs { try MediaURLPolicy.validateNetworkURL(job.url) }

        var pending: [SegmentJob] = []
        for job in jobs {
            if let size = completedSize(of: job, in: directory) {
                tracker.complete(job.index, size: size)
            } else {
                pending.append(job)
            }
        }
        guard !pending.isEmpty else { return }

        try await withThrowingTaskGroup(of: Void.self) { group in
            var iterator = pending.makeIterator()
            for _ in 0..<concurrency {
                guard let job = iterator.next() else { break }
                group.addTask { try await self.fetchWithRetry(job, headers: headers, directory: directory, tracker: tracker) }
            }
            while try await group.next() != nil {
                try Task.checkCancellation()
                if let job = iterator.next() {
                    group.addTask { try await self.fetchWithRetry(job, headers: headers, directory: directory, tracker: tracker) }
                }
            }
        }
    }

    /// Size of an already completed segment file, or nil when it must be (re)downloaded.
    func completedSize(of job: SegmentJob, in directory: URL) -> Int64? {
        let url = directory.appendingPathComponent(job.fileName)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value else { return nil }
        if let expected = job.expectedLength, size != expected { return nil }
        return size
    }

    private func fetchWithRetry(_ job: SegmentJob, headers: [HTTPHeader], directory: URL,
                                tracker: SegmentProgressTracker) async throws {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                let size = try await fetchOnce(job, headers: headers, directory: directory, tracker: tracker)
                tracker.complete(job.index, size: size)
                return
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                tracker.reset(job.index)
                // N1: a failure caused by losing the network does not use up a retry; wait for it.
                if NexusError.wrap(error).isRetryable, try await MediaThrottle.waitWhileOffline() { continue }
                attempt += 1
                guard retryPolicy.shouldRetry(attempt: attempt, error: error) else {
                    NexusLog.media.error("Segment \(job.fileName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                    throw NexusError.wrap(error)
                }
                let delay = retryPolicy.delay(forAttempt: attempt)
                NexusLog.media.info("Retrying segment \(job.fileName, privacy: .public) in \(delay, privacy: .public)s")
                try await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func fetchOnce(_ job: SegmentJob, headers: [HTTPHeader], directory: URL,
                           tracker: SegmentProgressTracker) async throws -> Int64 {
        let final = directory.appendingPathComponent(job.fileName)
        let part = directory.appendingPathComponent(job.fileName + ".part")
        var requestHeaders = headers.filter { $0.name.lowercased() != "range" }
        if let range = job.byteRange {
            requestHeaders.append(HTTPHeader(name: "Range", value: range.httpRangeHeaderValue))
        }
        let index = job.index
        let response = try await fetcher.download(job.url, headers: requestHeaders, to: part) { bytes in
            tracker.update(index, bytes: bytes)
        }
        try Task.checkCancellation()
        guard (200..<300).contains(response.statusCode) else {
            try? FileManager.default.removeItem(at: part)
            throw NexusError.httpStatus(response.statusCode)
        }
        if let range = job.byteRange {
            try normalizeRange(part, range: range, response: response)
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
        try fm.moveItem(at: part, to: final)
        let size = (try fm.attributesOfItem(atPath: final.path)[.size] as? NSNumber)?.int64Value ?? 0
        if let consume = MediaThrottle.consume { try await consume(Int(size)) }
        return size
    }

    /// Ensures `file` holds exactly `range`. A 206 must match the range; a 200 (server ignored the
    /// Range header) contains the full resource, from which the range is extracted.
    private func normalizeRange(_ file: URL, range: ByteRange, response: HTTPURLResponse) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        if response.statusCode == 206 {
            if let header = response.value(forHTTPHeaderField: "Content-Range") {
                guard let cr = ContentRange.parse(header), cr.satisfies(range, expectedTotal: nil),
                      cr.end == range.end else {
                    throw NexusError.invalidContentRange(header)
                }
            }
            guard size == range.length else { throw NexusError.sizeMismatch(expected: range.length, actual: size) }
            return
        }
        guard size > range.end else { throw NexusError.sizeMismatch(expected: range.end + 1, actual: size) }
        let sliced = file.appendingPathExtension("slice")
        try extract(range, from: file, to: sliced)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: sliced, to: file)
    }

    private func extract(_ range: ByteRange, from source: URL, to destination: URL) throws {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try input.seek(toOffset: UInt64(range.start))
        var remaining = range.length
        while remaining > 0 {
            try Task.checkCancellation()
            let chunk = try input.read(upToCount: Int(min(Int64(Self.copyChunk), remaining))) ?? Data()
            guard !chunk.isEmpty else { throw NexusError.sizeMismatch(expected: range.length, actual: range.length - remaining) }
            try output.write(contentsOf: chunk)
            remaining -= Int64(chunk.count)
        }
    }
}
