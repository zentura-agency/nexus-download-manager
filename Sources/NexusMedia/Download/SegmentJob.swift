import Foundation
import NexusCore

/// One file to fetch into the working directory (a media segment or an initialization section).
struct SegmentJob: Sendable, Hashable {
    /// Unique index across all tracks of one download (used for progress bookkeeping).
    var index: Int
    var url: URL
    var byteRange: ByteRange?
    /// File name inside the working directory (stable across resumes).
    var fileName: String

    /// Expected size when known up front (byte-range requests).
    var expectedLength: Int64? { byteRange?.length }
}

/// Ordered list of downloaded files making up one track, plus the jobs to fetch them.
struct TrackPlan: Sendable {
    /// Distinct jobs (an init section shared by many segments is fetched once).
    var jobs: [SegmentJob]
    /// File names in concatenation order (init sections may appear more than once).
    var assemblyOrder: [String]

    /// Builds a plan from ordered references; `initFor` returns the init section that must precede
    /// each segment (written again whenever it changes, e.g. after an HLS discontinuity).
    static func make(prefix: String, firstIndex: Int, segments: [MediaSegmentReference],
                     initialization: (Int) -> MediaSegmentReference?) -> TrackPlan {
        var jobs: [SegmentJob] = []
        var order: [String] = []
        var initNames: [MediaSegmentReference: String] = [:]
        var lastInit: MediaSegmentReference?
        var next = firstIndex
        for (i, seg) in segments.enumerated() {
            if let ref = initialization(i), ref != lastInit {
                let name: String
                if let existing = initNames[ref] {
                    name = existing
                } else {
                    name = "\(prefix)-init-\(initNames.count).seg"
                    initNames[ref] = name
                    jobs.append(SegmentJob(index: next, url: ref.url, byteRange: ref.byteRange, fileName: name))
                    next += 1
                }
                order.append(name)
                lastInit = ref
            }
            let name = String(format: "%@-%06d.seg", prefix, i)
            jobs.append(SegmentJob(index: next, url: seg.url, byteRange: seg.byteRange, fileName: name))
            order.append(name)
            next += 1
        }
        return TrackPlan(jobs: jobs, assemblyOrder: order)
    }

    var nextIndex: Int { (jobs.map(\.index).max() ?? -1) + 1 }
}
