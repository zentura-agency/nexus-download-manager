import Foundation
import NexusCore

/// Concrete segment list of one DASH representation.
public struct DASHResolvedSegments: Sendable, Hashable {
    public var initialization: MediaSegmentReference?
    public var media: [MediaSegmentReference]

    public init(initialization: MediaSegmentReference?, media: [MediaSegmentReference]) {
        self.initialization = initialization
        self.media = media
    }
}

/// Expands a representation's ``DASHSegmentSource`` into URLs (bounded by ``MediaLimits/maxSegments``).
public enum DASHSegmentResolver {
    public static func resolve(_ rep: DASHRepresentation,
                               maxSegments: Int = MediaLimits.maxSegments) throws -> DASHResolvedSegments {
        switch rep.segmentSource {
        case .single(let url):
            return DASHResolvedSegments(initialization: nil, media: [MediaSegmentReference(url: url)])
        case .list(let initialization, let segments):
            guard segments.count <= maxSegments else { throw tooMany(maxSegments) }
            guard !segments.isEmpty || initialization != nil else {
                throw NexusError.invalidArgument("DASH SegmentList has no segments")
            }
            return DASHResolvedSegments(initialization: initialization, media: segments)
        case .template(let template):
            return try resolveTemplate(template, rep: rep, maxSegments: maxSegments)
        }
    }

    private static func tooMany(_ max: Int) -> NexusError {
        .unsupported("more than \(max) segments")
    }

    private static func resolveTemplate(_ t: DASHSegmentTemplate, rep: DASHRepresentation,
                                        maxSegments: Int) throws -> DASHResolvedSegments {
        var initialization: MediaSegmentReference?
        if let initTemplate = t.initialization {
            let path = try DASHTemplateExpander.expand(initTemplate, values: .init(representationID: rep.id,
                                                                                  bandwidth: rep.bandwidth))
            initialization = MediaSegmentReference(url: try MediaURLPolicy.resolve(path, against: rep.baseURL))
        }
        guard let media = t.media else {
            return DASHResolvedSegments(initialization: initialization, media: [])
        }
        let points = try segmentPoints(t, periodDuration: rep.periodDuration, maxSegments: maxSegments)
        var refs: [MediaSegmentReference] = []
        refs.reserveCapacity(points.count)
        for p in points {
            let path = try DASHTemplateExpander.expand(media, values: .init(
                representationID: rep.id, bandwidth: rep.bandwidth, number: p.number, time: p.time))
            refs.append(MediaSegmentReference(url: try MediaURLPolicy.resolve(path, against: rep.baseURL)))
        }
        return DASHResolvedSegments(initialization: initialization, media: refs)
    }

    struct SegmentPoint: Hashable {
        var number: Int64
        var time: Int64
    }

    /// Segment numbers and presentation times for a template (timeline- or duration-based).
    static func segmentPoints(_ t: DASHSegmentTemplate, periodDuration: Double?,
                              maxSegments: Int) throws -> [SegmentPoint] {
        let timescale = max(1, t.timescale)
        // End of the period on the media timeline, when known.
        let periodEnd: Int64? = periodDuration.flatMap { d in
            let scaled = (d * Double(timescale)).rounded()
            guard scaled.isFinite, scaled < Double(Int64.max / 2) else { return nil }
            return t.presentationTimeOffset + Int64(scaled)
        }

        if let timeline = t.timeline, !timeline.isEmpty {
            var points: [SegmentPoint] = []
            var time: Int64 = timeline.first?.time ?? t.presentationTimeOffset
            var number = t.startNumber
            for (i, entry) in timeline.enumerated() {
                if let start = entry.time { time = start }
                var count: Int64
                if entry.repeatCount >= 0 {
                    count = Int64(entry.repeatCount) + 1
                } else {
                    let nextTime = i + 1 < timeline.count ? timeline[i + 1].time : nil
                    guard let end = nextTime ?? periodEnd else {
                        throw NexusError.invalidArgument("SegmentTimeline r=-1 without a known end")
                    }
                    let span = try checked(end.subtractingReportingOverflow(time))
                    count = span <= 0 ? 0 : span / entry.duration + (span % entry.duration == 0 ? 0 : 1)
                }
                guard count <= Int64(maxSegments) - Int64(points.count) else { throw tooMany(maxSegments) }
                for _ in 0..<count {
                    points.append(SegmentPoint(number: number, time: time))
                    time = try checked(time.addingReportingOverflow(entry.duration))
                    number = try checked(number.addingReportingOverflow(1))
                }
            }
            return points
        }

        guard let duration = t.duration, duration > 0 else {
            throw NexusError.invalidArgument("SegmentTemplate has neither duration nor SegmentTimeline")
        }
        guard let periodDuration, periodDuration > 0 else {
            throw NexusError.invalidArgument("cannot determine DASH segment count (unknown period duration)")
        }
        let exact = periodDuration * Double(timescale) / Double(duration)
        guard exact.isFinite, exact <= Double(maxSegments) + 1 else { throw tooMany(maxSegments) }
        // Tolerate floating point noise (e.g. 30.000000001 segments).
        let count = Int64((exact - 1e-6).rounded(.up))
        guard count <= Int64(maxSegments) else { throw tooMany(maxSegments) }
        var points: [SegmentPoint] = []
        points.reserveCapacity(Int(max(0, count)))
        for i in 0..<max(0, count) {
            let offset = try checked(i.multipliedReportingOverflow(by: duration))
            points.append(SegmentPoint(number: try checked(t.startNumber.addingReportingOverflow(i)),
                                       time: try checked(t.presentationTimeOffset.addingReportingOverflow(offset))))
        }
        return points
    }

    private static func checked(_ result: (partialValue: Int64, overflow: Bool)) throws -> Int64 {
        guard !result.overflow else { throw NexusError.invalidArgument("DASH segment timing overflow") }
        return result.partialValue
    }
}
