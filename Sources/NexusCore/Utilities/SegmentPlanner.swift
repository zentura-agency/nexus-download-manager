import Foundation

/// Pure functions for planning and re-balancing multi-connection HTTP downloads.
///
/// Strategy (IDM-style dynamic segmentation):
/// 1. The file is initially split into `connections` contiguous segments of near-equal size,
///    never smaller than `minimumSegmentSize`.
/// 2. When a connection finishes its segment and work remains, the segment with the most
///    remaining bytes is split at the midpoint of its *remaining* range; the active worker keeps
///    the first half and a new worker takes the second half.
public enum SegmentPlanner {
    /// Initial plan. Returns a single segment when size is small or ranges are not usable.
    public static func plan(totalSize: Int64, connections: Int, minimumSegmentSize: Int64) -> [ByteRange] {
        guard totalSize > 0 else { return [] }
        let minSize = max(1, minimumSegmentSize)
        let maxBySize = max(1, Int(min(Int64(Int.max), totalSize / minSize)))
        let count = max(1, min(connections, maxBySize))
        let base = totalSize / Int64(count)
        var remainder = totalSize % Int64(count)
        var ranges: [ByteRange] = []
        var start: Int64 = 0
        for _ in 0..<count {
            var len = base
            if remainder > 0 { len += 1; remainder -= 1 }
            ranges.append(ByteRange(start: start, end: start + len - 1))
            start += len
        }
        return ranges
    }

    /// Builds persisted segments from a plan.
    public static func segments(for downloadID: UUID, ranges: [ByteRange]) -> [DownloadSegment] {
        ranges.enumerated().map { DownloadSegment(downloadID: downloadID, index: $0.offset, start: $0.element.start, end: $0.element.end) }
    }

    /// Chooses a segment to split for an idle worker.
    /// - Parameters:
    ///   - segments: current segments.
    ///   - activeIndices: segments currently being downloaded (splitting an idle, incomplete
    ///     segment is never needed — it can simply be assigned).
    ///   - minimumRemaining: do not split when the second half would be smaller than this.
    /// - Returns: index (into `segments`) of the segment to shrink, its new end, and the new range
    ///   for the additional segment; nil when no split is worthwhile.
    public static func splitCandidate(
        segments: [DownloadSegment], activeIndices: Set<Int>, minimumRemaining: Int64
    ) -> (position: Int, newEnd: Int64, newRange: ByteRange)? {
        var best: (position: Int, remaining: Int64)?
        for (pos, seg) in segments.enumerated() where activeIndices.contains(seg.index) && !seg.isComplete {
            if seg.remaining > (best?.remaining ?? 0) { best = (pos, seg.remaining) }
        }
        guard let b = best else { return nil }
        let seg = segments[b.position]
        let half = seg.remaining / 2
        guard half >= max(1, minimumRemaining) else { return nil }
        let splitAt = seg.nextOffset + (seg.remaining - half)
        return (b.position, splitAt - 1, ByteRange(start: splitAt, end: seg.end))
    }

    /// Validates that segments exactly tile `[0, totalSize)` without overlaps or gaps.
    public static func validateCoverage(_ segments: [DownloadSegment], totalSize: Int64) -> Bool {
        let sorted = segments.sorted { $0.start < $1.start }
        var expected: Int64 = 0
        for s in sorted {
            guard s.start == expected, s.end >= s.start, s.downloaded >= 0, s.downloaded <= s.length else { return false }
            expected = s.end + 1
        }
        return expected == totalSize
    }

    /// Total bytes downloaded across segments.
    public static func downloadedBytes(_ segments: [DownloadSegment]) -> Int64 {
        segments.reduce(0) { $0 + min($1.downloaded, $1.length) }
    }
}

/// Parsed `Content-Range` header (`bytes start-end/total` or `bytes */total`).
public struct ContentRange: Sendable, Hashable {
    public var start: Int64?
    public var end: Int64?
    /// nil when the server sent `*` for the complete length.
    public var total: Int64?

    public init(start: Int64?, end: Int64?, total: Int64?) {
        self.start = start
        self.end = end
        self.total = total
    }

    public static func parse(_ header: String) -> ContentRange? {
        let s = header.trimmingCharacters(in: .whitespaces)
        guard s.lowercased().hasPrefix("bytes") else { return nil }
        let rest = s.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " ="))
        let parts = rest.split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let totalPart = parts[1].trimmingCharacters(in: .whitespaces)
        let total: Int64? = totalPart == "*" ? nil : Int64(totalPart)
        if totalPart != "*" && total == nil { return nil }
        let rangePart = parts[0].trimmingCharacters(in: .whitespaces)
        if rangePart == "*" { return ContentRange(start: nil, end: nil, total: total) }
        let se = rangePart.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard se.count == 2, let a = Int64(se[0]), let b = Int64(se[1]), a >= 0, b >= a else { return nil }
        if let t = total, b >= t { return nil }
        return ContentRange(start: a, end: b, total: total)
    }

    /// True when this response exactly satisfies the requested range.
    public func satisfies(_ requested: ByteRange, expectedTotal: Int64?) -> Bool {
        guard let s = start, let e = end else { return false }
        if let t = expectedTotal, let tt = total, t != tt { return false }
        return s == requested.start && e <= requested.end && e >= s
    }
}
