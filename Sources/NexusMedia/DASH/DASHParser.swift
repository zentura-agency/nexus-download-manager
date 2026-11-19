import Foundation
import NexusCore

/// MPEG-DASH MPD parser (static/on-demand presentations).
///
/// **Protection policy (mandatory):** any `ContentProtection` element anywhere in the MPD
/// (Widevine, PlayReady, CENC `mp4protection`, ClearKey, …) makes the parser throw
/// ``NexusError/protectedContent(_:)``. Nexus never attempts to obtain licenses or decrypt.
///
/// `type="dynamic"` (live) presentations throw ``NexusError/unsupported(_:)`` (`"live streams"`).
public enum DASHParser {
    /// Parses MPD bytes. `manifestURL` is the MPD's final URL (root of the BaseURL chain).
    public static func parse(_ data: Data, manifestURL: URL) throws -> DASHManifest {
        let root = try XMLTreeBuilder.parse(data)
        guard root.name == "MPD" else { throw NexusError.invalidArgument("not a DASH manifest (root is <\(root.name)>)") }

        if root.containsDescendant(named: "ContentProtection") {
            throw NexusError.protectedContent("DASH stream uses DRM (ContentProtection)")
        }
        if root[attribute: "type"]?.lowercased() == "dynamic" {
            throw NexusError.unsupported("live streams")
        }

        let mpdBase = try resolveBaseURL(of: root, parent: manifestURL)
        let presentationDuration = root[attribute: "mediaPresentationDuration"].flatMap(ISO8601Duration.seconds)

        let periodNodes = root.children("Period")
        guard !periodNodes.isEmpty else { throw NexusError.invalidArgument("DASH manifest has no Period") }

        var periods: [DASHPeriod] = []
        var previousEnd: Double? = 0
        for (index, node) in periodNodes.enumerated() {
            let start = node[attribute: "start"].flatMap(ISO8601Duration.seconds) ?? previousEnd
            var duration = node[attribute: "duration"].flatMap(ISO8601Duration.seconds)
            if duration == nil {
                if index + 1 < periodNodes.count,
                   let nextStart = periodNodes[index + 1][attribute: "start"].flatMap(ISO8601Duration.seconds),
                   let s = start {
                    duration = max(0, nextStart - s)
                } else if index == periodNodes.count - 1, let total = presentationDuration {
                    duration = max(0, total - (start ?? 0))
                }
            }
            previousEnd = start.flatMap { s in duration.map { s + $0 } }
            periods.append(try parsePeriod(node, parentBase: mpdBase, start: start, duration: duration))
        }
        return DASHManifest(mediaPresentationDuration: presentationDuration, periods: periods)
    }

    // MARK: - Structure

    private static func parsePeriod(_ node: XMLElementNode, parentBase: URL, start: Double?,
                                    duration: Double?) throws -> DASHPeriod {
        let base = try resolveBaseURL(of: node, parent: parentBase)
        let periodInheritance = SegmentInheritance().adding(node)
        var sets: [DASHAdaptationSet] = []
        for setNode in node.children("AdaptationSet") {
            let setBase = try resolveBaseURL(of: setNode, parent: base)
            let setInheritance = periodInheritance.adding(setNode)
            let setMime = setNode[attribute: "mimeType"]
            let setCodecs = setNode[attribute: "codecs"]
            let setLang = setNode[attribute: "lang"]
            let declaredType = setNode[attribute: "contentType"]
            var reps: [DASHRepresentation] = []
            for (i, repNode) in setNode.children("Representation").enumerated() {
                let repBase = try resolveBaseURL(of: repNode, parent: setBase)
                let mime = repNode[attribute: "mimeType"] ?? setMime
                let codecs = repNode[attribute: "codecs"] ?? setCodecs
                let type = contentType(declared: declaredType, mimeType: mime, codecs: codecs)
                let id = repNode[attribute: "id"] ?? "\(setNode[attribute: "id"] ?? "set")-\(i)"
                let source = try setInheritance.adding(repNode).segmentSource(baseURL: repBase)
                reps.append(DASHRepresentation(
                    id: id, contentType: type, mimeType: mime, codecs: codecs,
                    bandwidth: repNode[attribute: "bandwidth"].flatMap { Int($0) },
                    width: (repNode[attribute: "width"] ?? setNode[attribute: "width"]).flatMap { Int($0) },
                    height: (repNode[attribute: "height"] ?? setNode[attribute: "height"]).flatMap { Int($0) },
                    language: setLang, baseURL: repBase, segmentSource: source, periodDuration: duration))
            }
            let setType = reps.first?.contentType ?? contentType(declared: declaredType, mimeType: setMime, codecs: setCodecs)
            sets.append(DASHAdaptationSet(id: setNode[attribute: "id"], contentType: setType, mimeType: setMime,
                                          language: setLang, representations: reps))
        }
        return DASHPeriod(id: node[attribute: "id"], start: start, duration: duration, adaptationSets: sets)
    }

    /// Resolves the first `BaseURL` child of `node` against `parent` (or returns `parent`).
    static func resolveBaseURL(of node: XMLElementNode, parent: URL) throws -> URL {
        guard let text = node.child("BaseURL")?.text, !text.isEmpty else { return parent }
        return try MediaURLPolicy.resolve(text, against: parent)
    }

    static func contentType(declared: String?, mimeType: String?, codecs: String?) -> DASHContentType {
        if let d = declared?.lowercased(), let t = DASHContentType(rawValue: d) { return t }
        if let m = mimeType?.lowercased() {
            if m.hasPrefix("video/") { return .video }
            if m.hasPrefix("audio/") { return .audio }
            if m.hasPrefix("text/") || m.contains("ttml") || m.contains("vtt") { return .text }
        }
        if let c = codecs?.lowercased() {
            let videoPrefixes = ["avc", "hvc", "hev", "vp8", "vp9", "vp09", "av01", "dvh"]
            let audioPrefixes = ["mp4a", "opus", "ac-3", "ec-3", "vorbis", "flac", "dtsc"]
            if videoPrefixes.contains(where: c.hasPrefix) { return .video }
            if audioPrefixes.contains(where: c.hasPrefix) { return .audio }
            if c.hasPrefix("stpp") || c.hasPrefix("wvtt") { return .text }
        }
        return .other
    }
}

// MARK: - Segment information inheritance

/// Accumulates `SegmentTemplate`, `SegmentList` and `SegmentBase` from Period → AdaptationSet →
/// Representation; lower levels override attributes of higher ones.
private struct SegmentInheritance {
    enum Kind { case template, list, base }

    var template: DASHSegmentTemplate?
    var list: XMLElementNode?
    /// Addressing scheme declared at the lowest level seen so far.
    var kind: Kind?

    func adding(_ node: XMLElementNode) -> SegmentInheritance {
        var next = self
        if node.child("SegmentBase") != nil { next.kind = .base }
        if let l = node.child("SegmentList") {
            next.list = l
            next.kind = .list
        }
        if let t = node.child("SegmentTemplate") {
            next.template = Self.merge(t, into: next.template ?? DASHSegmentTemplate())
            next.kind = .template
        }
        return next
    }

    func segmentSource(baseURL: URL) throws -> DASHSegmentSource {
        if kind == .template, let t = template, t.media != nil || t.initialization != nil {
            return .template(t)
        }
        if kind == .list, let list {
            var initialization: MediaSegmentReference?
            if let i = list.child("Initialization") {
                let url = try i[attribute: "sourceURL"].map { try MediaURLPolicy.resolve($0, against: baseURL) } ?? baseURL
                initialization = MediaSegmentReference(url: url, byteRange: try i[attribute: "range"].map(Self.parseRange))
            }
            let urlNodes = list.children("SegmentURL")
            guard urlNodes.count <= MediaLimits.maxSegments else {
                throw NexusError.unsupported("more than \(MediaLimits.maxSegments) segments")
            }
            let segments = try urlNodes.map { s in
                let url = try s[attribute: "media"].map { try MediaURLPolicy.resolve($0, against: baseURL) } ?? baseURL
                return MediaSegmentReference(url: url, byteRange: try s[attribute: "mediaRange"].map(Self.parseRange))
            }
            return .list(initialization: initialization, segments: segments)
        }
        // SegmentBase (indexed single file) or a plain BaseURL: download the file as a whole.
        return .single(baseURL)
    }

    static func merge(_ node: XMLElementNode, into base: DASHSegmentTemplate) -> DASHSegmentTemplate {
        var t = base
        if let v = node[attribute: "media"] { t.media = v }
        if let v = node[attribute: "initialization"] { t.initialization = v }
        if let v = node[attribute: "startNumber"].flatMap({ Int64($0) }) { t.startNumber = v }
        if let v = node[attribute: "timescale"].flatMap({ Int64($0) }), v > 0 { t.timescale = v }
        if let v = node[attribute: "duration"].flatMap({ Int64($0) }), v > 0 { t.duration = v }
        if let v = node[attribute: "presentationTimeOffset"].flatMap({ Int64($0) }) { t.presentationTimeOffset = v }
        if let timeline = node.child("SegmentTimeline") {
            t.timeline = timeline.children("S").compactMap { s in
                guard let d = s[attribute: "d"].flatMap({ Int64($0) }), d > 0 else { return nil }
                return DASHTimelineEntry(time: s[attribute: "t"].flatMap { Int64($0) }, duration: d,
                                         repeatCount: s[attribute: "r"].flatMap { Int($0) } ?? 0)
            }
        }
        return t
    }

    /// `first-last` inclusive byte range.
    static func parseRange(_ text: String) throws -> ByteRange {
        let parts = text.split(separator: "-", maxSplits: 1)
        guard parts.count == 2, let a = Int64(parts[0].trimmingCharacters(in: .whitespaces)),
              let b = Int64(parts[1].trimmingCharacters(in: .whitespaces)), a >= 0, b >= a else {
            throw NexusError.invalidArgument("malformed DASH byte range \(text)")
        }
        return ByteRange(start: a, end: b)
    }
}
