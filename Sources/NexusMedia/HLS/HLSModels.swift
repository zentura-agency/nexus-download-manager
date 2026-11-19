import Foundation
import NexusCore

/// `EXT-X-MAP` media initialization section (fMP4 init segment).
public struct HLSMap: Sendable, Hashable {
    public var url: URL
    public var byteRange: ByteRange?

    public init(url: URL, byteRange: ByteRange? = nil) {
        self.url = url
        self.byteRange = byteRange
    }

    public var reference: MediaSegmentReference { MediaSegmentReference(url: url, byteRange: byteRange) }
}

/// One media segment of an HLS media playlist.
public struct HLSSegment: Sendable, Hashable {
    public var url: URL
    public var duration: Double
    /// Absolute inclusive byte range when `EXT-X-BYTERANGE` applies.
    public var byteRange: ByteRange?
    /// Initialization section in effect for this segment.
    public var map: HLSMap?
    /// Preceded by `EXT-X-DISCONTINUITY`.
    public var discontinuity: Bool
    public var sequenceNumber: Int

    public init(url: URL, duration: Double, byteRange: ByteRange? = nil, map: HLSMap? = nil,
                discontinuity: Bool = false, sequenceNumber: Int = 0) {
        self.url = url
        self.duration = duration
        self.byteRange = byteRange
        self.map = map
        self.discontinuity = discontinuity
        self.sequenceNumber = sequenceNumber
    }

    public var reference: MediaSegmentReference { MediaSegmentReference(url: url, byteRange: byteRange) }
}

/// A complete (VOD) HLS media playlist.
public struct HLSMediaPlaylist: Sendable, Hashable {
    public var targetDuration: Double?
    public var mediaSequence: Int
    public var playlistType: String?
    public var hasEndList: Bool
    public var segments: [HLSSegment]

    public init(targetDuration: Double?, mediaSequence: Int, playlistType: String?, hasEndList: Bool,
                segments: [HLSSegment]) {
        self.targetDuration = targetDuration
        self.mediaSequence = mediaSequence
        self.playlistType = playlistType
        self.hasEndList = hasEndList
        self.segments = segments
    }

    /// Sum of all `EXTINF` durations in seconds.
    public var totalDuration: Double { segments.reduce(0) { $0 + $1.duration } }

    /// True when segments are fragmented MP4 (an `EXT-X-MAP` initialization section is present).
    public var usesFragmentedMP4: Bool { segments.contains { $0.map != nil } }

    /// Sum of all byte ranges when every segment (and map) declares one; otherwise nil.
    public var declaredByteSize: Int64? {
        var total: Int64 = 0
        var maps = Set<HLSMap>()
        for s in segments {
            guard let r = s.byteRange else { return nil }
            total += r.length
            if let m = s.map { maps.insert(m) }
        }
        for m in maps {
            guard let r = m.byteRange else { return nil }
            total += r.length
        }
        return total
    }

    /// Lower-cased extension of the first media segment path (e.g. "ts", "m4s", "aac").
    public var segmentExtension: String? {
        guard let first = segments.first else { return nil }
        let ext = first.url.pathExtension.lowercased()
        return ext.isEmpty ? nil : ext
    }
}

/// `EXT-X-STREAM-INF` variant stream from a master playlist.
public struct HLSVariantStream: Sendable, Hashable {
    public var url: URL
    public var bandwidth: Int?
    public var averageBandwidth: Int?
    public var width: Int?
    public var height: Int?
    public var codecs: String?
    public var frameRate: Double?
    public var audioGroupID: String?

    public init(url: URL, bandwidth: Int? = nil, averageBandwidth: Int? = nil, width: Int? = nil,
                height: Int? = nil, codecs: String? = nil, frameRate: Double? = nil, audioGroupID: String? = nil) {
        self.url = url
        self.bandwidth = bandwidth
        self.averageBandwidth = averageBandwidth
        self.width = width
        self.height = height
        self.codecs = codecs
        self.frameRate = frameRate
        self.audioGroupID = audioGroupID
    }
}

/// `EXT-X-MEDIA` rendition.
public struct HLSRendition: Sendable, Hashable {
    public var type: String
    public var groupID: String
    public var name: String?
    public var language: String?
    public var isDefault: Bool
    public var autoselect: Bool
    /// nil when the rendition is muxed into the variant stream.
    public var url: URL?

    public init(type: String, groupID: String, name: String? = nil, language: String? = nil,
                isDefault: Bool = false, autoselect: Bool = false, url: URL? = nil) {
        self.type = type
        self.groupID = groupID
        self.name = name
        self.language = language
        self.isDefault = isDefault
        self.autoselect = autoselect
        self.url = url
    }
}

/// HLS master (multivariant) playlist.
public struct HLSMasterPlaylist: Sendable, Hashable {
    public var variants: [HLSVariantStream]
    public var renditions: [HLSRendition]

    public init(variants: [HLSVariantStream], renditions: [HLSRendition]) {
        self.variants = variants
        self.renditions = renditions
    }

    /// Preferred separate audio rendition of `groupID` (DEFAULT, then AUTOSELECT, then first) that has a URI.
    /// Returns nil when the group's audio is muxed into the variant.
    public func audioRendition(forGroup groupID: String) -> HLSRendition? {
        let group = renditions.filter { $0.type.uppercased() == "AUDIO" && $0.groupID == groupID && $0.url != nil }
        return group.first(where: \.isDefault) ?? group.first(where: \.autoselect) ?? group.first
    }

    /// Variant with the highest bandwidth (first one on ties).
    public var bestVariant: HLSVariantStream? {
        variants.enumerated().max { a, b in
            let ab = a.element.bandwidth ?? 0, bb = b.element.bandwidth ?? 0
            return ab == bb ? a.offset > b.offset : ab < bb
        }?.element
    }
}

/// Either kind of HLS playlist.
public enum HLSPlaylist: Sendable, Hashable {
    case master(HLSMasterPlaylist)
    case media(HLSMediaPlaylist)
}
