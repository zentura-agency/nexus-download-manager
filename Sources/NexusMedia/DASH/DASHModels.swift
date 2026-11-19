import Foundation
import NexusCore

/// Content type of a DASH adaptation set / representation.
public enum DASHContentType: String, Sendable, Hashable, Codable {
    case video, audio, text, other
}

/// One `S` element of a `SegmentTimeline`.
public struct DASHTimelineEntry: Sendable, Hashable {
    /// Presentation time (`t`), nil = continues from the previous entry.
    public var time: Int64?
    public var duration: Int64
    /// Repeat count (`r`); -1 = repeat until the next entry or the end of the period.
    public var repeatCount: Int

    public init(time: Int64?, duration: Int64, repeatCount: Int) {
        self.time = time
        self.duration = duration
        self.repeatCount = repeatCount
    }
}

/// Effective (inherited and merged) `SegmentTemplate` of a representation.
public struct DASHSegmentTemplate: Sendable, Hashable {
    public var media: String?
    public var initialization: String?
    public var startNumber: Int64
    public var timescale: Int64
    public var duration: Int64?
    public var presentationTimeOffset: Int64
    public var timeline: [DASHTimelineEntry]?

    public init(media: String? = nil, initialization: String? = nil, startNumber: Int64 = 1, timescale: Int64 = 1,
                duration: Int64? = nil, presentationTimeOffset: Int64 = 0, timeline: [DASHTimelineEntry]? = nil) {
        self.media = media
        self.initialization = initialization
        self.startNumber = startNumber
        self.timescale = timescale
        self.duration = duration
        self.presentationTimeOffset = presentationTimeOffset
        self.timeline = timeline
    }
}

/// How the segments of a representation are addressed.
public enum DASHSegmentSource: Sendable, Hashable {
    /// `SegmentBase` or a bare `BaseURL`: the whole track is one file.
    case single(URL)
    /// `SegmentList` with explicit `SegmentURL`s.
    case list(initialization: MediaSegmentReference?, segments: [MediaSegmentReference])
    /// `SegmentTemplate` (number- or timeline-based), resolved by ``DASHSegmentResolver``.
    case template(DASHSegmentTemplate)
}

/// A DASH `Representation` with all inherited attributes applied.
public struct DASHRepresentation: Sendable, Hashable {
    public var id: String
    public var contentType: DASHContentType
    public var mimeType: String?
    public var codecs: String?
    public var bandwidth: Int?
    public var width: Int?
    public var height: Int?
    public var language: String?
    /// Fully resolved BaseURL chain (MPD → Period → AdaptationSet → Representation).
    public var baseURL: URL
    public var segmentSource: DASHSegmentSource
    /// Duration of the containing period in seconds, when known.
    public var periodDuration: Double?

    public init(id: String, contentType: DASHContentType, mimeType: String?, codecs: String?, bandwidth: Int?,
                width: Int?, height: Int?, language: String?, baseURL: URL, segmentSource: DASHSegmentSource,
                periodDuration: Double?) {
        self.id = id
        self.contentType = contentType
        self.mimeType = mimeType
        self.codecs = codecs
        self.bandwidth = bandwidth
        self.width = width
        self.height = height
        self.language = language
        self.baseURL = baseURL
        self.segmentSource = segmentSource
        self.periodDuration = periodDuration
    }

    /// True for WebM representations (cannot be muxed with AVFoundation).
    public var isWebM: Bool { mimeType?.lowercased().contains("webm") ?? false }
}

public struct DASHAdaptationSet: Sendable, Hashable {
    public var id: String?
    public var contentType: DASHContentType
    public var mimeType: String?
    public var language: String?
    public var representations: [DASHRepresentation]

    public init(id: String?, contentType: DASHContentType, mimeType: String?, language: String?,
                representations: [DASHRepresentation]) {
        self.id = id
        self.contentType = contentType
        self.mimeType = mimeType
        self.language = language
        self.representations = representations
    }
}

public struct DASHPeriod: Sendable, Hashable {
    public var id: String?
    public var start: Double?
    public var duration: Double?
    public var adaptationSets: [DASHAdaptationSet]

    public init(id: String?, start: Double?, duration: Double?, adaptationSets: [DASHAdaptationSet]) {
        self.id = id
        self.start = start
        self.duration = duration
        self.adaptationSets = adaptationSets
    }

    public var representations: [DASHRepresentation] { adaptationSets.flatMap(\.representations) }
}

/// A static (on-demand) DASH media presentation.
public struct DASHManifest: Sendable, Hashable {
    /// `mediaPresentationDuration` in seconds.
    public var mediaPresentationDuration: Double?
    public var periods: [DASHPeriod]

    public init(mediaPresentationDuration: Double?, periods: [DASHPeriod]) {
        self.mediaPresentationDuration = mediaPresentationDuration
        self.periods = periods
    }

    /// Presentation duration (MPD attribute, else the sum of period durations).
    public var durationSeconds: Double? {
        if let d = mediaPresentationDuration { return d }
        let ds = periods.compactMap(\.duration)
        return ds.count == periods.count && !ds.isEmpty ? ds.reduce(0, +) : nil
    }

    /// Representations with `id` across all periods (in period order).
    public func representations(withID id: String) -> [DASHRepresentation] {
        periods.compactMap { p in p.representations.first { $0.id == id } }
    }
}
