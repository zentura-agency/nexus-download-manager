import Testing
import Foundation
@testable import NexusCore

@Suite("Segment planning")
struct SegmentPlannerTests {
    @Test("Plan tiles the whole file without gaps or overlaps", arguments: [
        (Int64(1), 8), (Int64(1_000), 8), (Int64(10 << 20), 8), (Int64(10 << 20) + 7, 8),
        (Int64(100 << 20), 16), (Int64(3 << 20), 32), (Int64(5_000_001), 3),
    ])
    func coverage(size: Int64, connections: Int) {
        let ranges = SegmentPlanner.plan(totalSize: size, connections: connections, minimumSegmentSize: 1 << 20)
        let segs = SegmentPlanner.segments(for: UUID(), ranges: ranges)
        #expect(SegmentPlanner.validateCoverage(segs, totalSize: size))
        #expect(ranges.count <= connections)
        #expect(ranges.count >= 1)
    }

    @Test("Minimum segment size limits connection count")
    func minimumSize() {
        let ranges = SegmentPlanner.plan(totalSize: 3 << 20, connections: 8, minimumSegmentSize: 1 << 20)
        #expect(ranges.count == 3)
        let single = SegmentPlanner.plan(totalSize: 100, connections: 8, minimumSegmentSize: 1 << 20)
        #expect(single == [ByteRange(start: 0, end: 99)])
    }

    @Test("Zero-size files produce no segments")
    func zero() {
        #expect(SegmentPlanner.plan(totalSize: 0, connections: 8, minimumSegmentSize: 1).isEmpty)
    }

    @Test("Segment sizes differ by at most one byte")
    func balanced() {
        let ranges = SegmentPlanner.plan(totalSize: 10_000_003, connections: 7, minimumSegmentSize: 1)
        let lengths = ranges.map(\.length)
        #expect((lengths.max() ?? 0) - (lengths.min() ?? 0) <= 1)
    }

    @Test("Split candidate halves the largest active remaining segment")
    func split() throws {
        let id = UUID()
        var segs = SegmentPlanner.segments(for: id, ranges: SegmentPlanner.plan(totalSize: 8 << 20, connections: 2, minimumSegmentSize: 1 << 20))
        segs[0].downloaded = segs[0].length // first complete
        segs[1].downloaded = 1 << 20        // second partially done
        let c = try #require(SegmentPlanner.splitCandidate(segments: segs, activeIndices: [1], minimumRemaining: 256 << 10))
        #expect(c.position == 1)
        let remaining = segs[1].remaining
        #expect(c.newRange.end == segs[1].end)
        #expect(c.newEnd + 1 == c.newRange.start)
        #expect(c.newRange.length == remaining / 2)
        // Apply split and validate coverage.
        segs[1].end = c.newEnd
        segs.append(DownloadSegment(downloadID: id, index: 2, start: c.newRange.start, end: c.newRange.end))
        #expect(SegmentPlanner.validateCoverage(segs, totalSize: 8 << 20))
    }

    @Test("No split when remainder is below the minimum")
    func noSplit() {
        let id = UUID()
        var segs = [DownloadSegment(downloadID: id, index: 0, start: 0, end: 1023)]
        segs[0].downloaded = 1000
        #expect(SegmentPlanner.splitCandidate(segments: segs, activeIndices: [0], minimumRemaining: 64) == nil)
        #expect(SegmentPlanner.splitCandidate(segments: segs, activeIndices: [], minimumRemaining: 1) == nil)
    }

    @Test("Coverage validation detects gaps and overlaps")
    func invalidCoverage() {
        let id = UUID()
        let gap = [DownloadSegment(downloadID: id, index: 0, start: 0, end: 9),
                   DownloadSegment(downloadID: id, index: 1, start: 11, end: 19)]
        #expect(!SegmentPlanner.validateCoverage(gap, totalSize: 20))
        let overlap = [DownloadSegment(downloadID: id, index: 0, start: 0, end: 10),
                       DownloadSegment(downloadID: id, index: 1, start: 10, end: 19)]
        #expect(!SegmentPlanner.validateCoverage(overlap, totalSize: 20))
        let over = [DownloadSegment(downloadID: id, index: 0, start: 0, end: 19, downloaded: 21)]
        #expect(!SegmentPlanner.validateCoverage(over, totalSize: 20))
    }

    @Test("Segment arithmetic")
    func segmentMath() {
        var s = DownloadSegment(downloadID: UUID(), index: 0, start: 100, end: 199)
        #expect(s.length == 100)
        #expect(s.remainingRange == ByteRange(start: 100, end: 199))
        s.downloaded = 40
        #expect(s.nextOffset == 140)
        #expect(s.remaining == 60)
        #expect(s.remainingRange?.httpRangeHeaderValue == "bytes=140-199")
        s.downloaded = 100
        #expect(s.isComplete)
        #expect(s.remainingRange == nil)
    }
}

@Suite("HTTP Content-Range validation")
struct ContentRangeTests {
    @Test func parsesStandardForms() throws {
        let r = try #require(ContentRange.parse("bytes 0-99/1000"))
        #expect(r.start == 0 && r.end == 99 && r.total == 1000)
        let star = try #require(ContentRange.parse("bytes 10-19/*"))
        #expect(star.total == nil)
        let unsat = try #require(ContentRange.parse("bytes */1000"))
        #expect(unsat.start == nil && unsat.total == 1000)
    }

    @Test("Rejects malformed headers", arguments: [
        "", "bytes", "bytes 5-1/10", "bytes 0-10/10", "items 0-1/2", "bytes a-b/10", "bytes 0-1/x", "bytes -1-5/10",
    ])
    func rejects(_ header: String) {
        #expect(ContentRange.parse(header) == nil)
    }

    @Test func satisfiesRequestedRange() throws {
        let r = try #require(ContentRange.parse("bytes 100-199/1000"))
        #expect(r.satisfies(ByteRange(start: 100, end: 199), expectedTotal: 1000))
        #expect(!r.satisfies(ByteRange(start: 101, end: 199), expectedTotal: 1000))
        #expect(!r.satisfies(ByteRange(start: 100, end: 199), expectedTotal: 999))
        #expect(!r.satisfies(ByteRange(start: 100, end: 150), expectedTotal: 1000))
    }
}
