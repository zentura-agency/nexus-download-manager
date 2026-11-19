import Foundation
import NexusCore

/// Pure HLS (RFC 8216) playlist parser.
///
/// **Protection policy (mandatory):** any `EXT-X-KEY` or `EXT-X-SESSION-KEY` whose `METHOD` is not
/// `NONE` (AES-128, SAMPLE-AES, SAMPLE-AES-CTR, FairPlay `skd://` keys, …) makes the parser throw
/// ``NexusError/protectedContent(_:)``. Nexus never fetches keys and never attempts decryption.
///
/// Live playlists (no `EXT-X-ENDLIST` and not `EXT-X-PLAYLIST-TYPE:VOD`) are rejected with
/// ``NexusError/unsupported(_:)`` (`"live streams"`).
public enum HLSParser {
    /// Parses either a master or a media playlist. `baseURL` is the playlist's (final) URL.
    public static func parse(_ text: String, baseURL: URL) throws -> HLSPlaylist {
        let lines = try playlistLines(text)
        if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) {
            return .master(try parseMaster(lines: lines, baseURL: baseURL))
        }
        return .media(try parseMedia(lines: lines, baseURL: baseURL))
    }

    /// Parses a master playlist (throws if `text` is not an HLS playlist).
    public static func parseMaster(_ text: String, baseURL: URL) throws -> HLSMasterPlaylist {
        try parseMaster(lines: playlistLines(text), baseURL: baseURL)
    }

    /// Parses a media playlist (throws if `text` is not an HLS playlist, is live, or is encrypted).
    public static func parseMedia(_ text: String, baseURL: URL) throws -> HLSMediaPlaylist {
        try parseMedia(lines: playlistLines(text), baseURL: baseURL)
    }

    // MARK: - Lines

    static func playlistLines(_ text: String) throws -> [Substring] {
        var body = Substring(text)
        if body.hasPrefix("\u{FEFF}") { body = body.dropFirst() }
        let lines = body.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { Substring($0) }
        guard let first = lines.first, first.hasPrefix("#EXTM3U") else {
            throw NexusError.invalidArgument("not an HLS playlist (missing #EXTM3U)")
        }
        return lines
    }

    private static func tagValue(_ line: Substring, _ tag: String) -> Substring? {
        guard line.hasPrefix(tag) else { return nil }
        var rest = line.dropFirst(tag.count)
        if rest.first == ":" { rest = rest.dropFirst() } else if !rest.isEmpty { return nil }
        return rest
    }

    // MARK: - Protection

    /// Throws ``NexusError/protectedContent(_:)`` when a key tag declares encryption.
    static func checkKeyTag(_ attributes: HLSAttributeList, tag: String) throws {
        let method = attributes["METHOD"]?.uppercased() ?? ""
        let uri = attributes["URI"]?.lowercased() ?? ""
        if method != "NONE" || uri.hasPrefix("skd:") {
            let shown = method.isEmpty ? "unspecified" : method
            let drm = uri.hasPrefix("skd:") ? ", FairPlay" : ""
            throw NexusError.protectedContent("HLS stream is encrypted (\(tag) METHOD=\(shown)\(drm))")
        }
    }

    // MARK: - Master

    static func parseMaster(lines: [Substring], baseURL: URL) throws -> HLSMasterPlaylist {
        var variants: [HLSVariantStream] = []
        var renditions: [HLSRendition] = []
        var pendingStream: HLSAttributeList?

        for line in lines {
            if let v = tagValue(line, "#EXT-X-STREAM-INF") {
                pendingStream = HLSAttributeList(parsing: v)
            } else if let v = tagValue(line, "#EXT-X-MEDIA") {
                let a = HLSAttributeList(parsing: v)
                guard let type = a["TYPE"], let group = a["GROUP-ID"] else { continue }
                let url = try a["URI"].map { try MediaURLPolicy.resolve($0, against: baseURL) }
                renditions.append(HLSRendition(type: type.uppercased(), groupID: group, name: a["NAME"],
                                               language: a["LANGUAGE"], isDefault: a.flag("DEFAULT"),
                                               autoselect: a.flag("AUTOSELECT"), url: url))
            } else if let v = tagValue(line, "#EXT-X-SESSION-KEY") {
                try checkKeyTag(HLSAttributeList(parsing: v), tag: "EXT-X-SESSION-KEY")
            } else if let v = tagValue(line, "#EXT-X-KEY") {
                try checkKeyTag(HLSAttributeList(parsing: v), tag: "EXT-X-KEY")
            } else if line.hasPrefix("#") {
                continue
            } else if let a = pendingStream {
                pendingStream = nil
                let url = try MediaURLPolicy.resolve(String(line), against: baseURL)
                let res = a.resolution()
                variants.append(HLSVariantStream(
                    url: url, bandwidth: a.integer("BANDWIDTH"), averageBandwidth: a.integer("AVERAGE-BANDWIDTH"),
                    width: res?.width, height: res?.height, codecs: a["CODECS"],
                    frameRate: a.decimal("FRAME-RATE"), audioGroupID: a["AUDIO"]))
                guard variants.count <= MediaLimits.maxVariantStreams else {
                    throw NexusError.unsupported("more than \(MediaLimits.maxVariantStreams) variant streams")
                }
            }
        }
        guard !variants.isEmpty else { throw NexusError.invalidArgument("HLS master playlist has no variants") }
        return HLSMasterPlaylist(variants: variants, renditions: renditions)
    }

    // MARK: - Media

    static func parseMedia(lines: [Substring], baseURL: URL) throws -> HLSMediaPlaylist {
        var segments: [HLSSegment] = []
        var targetDuration: Double?
        var mediaSequence = 0
        var playlistType: String?
        var hasEndList = false

        var pendingDuration: Double?
        var pendingRange: (length: Int64, offset: Int64?)?
        var pendingDiscontinuity = false
        var currentMap: HLSMap?
        // End offset (exclusive) of the previous sub-range per resource, for BYTERANGE without offset.
        var lastRangeEnd: [URL: Int64] = [:]

        for line in lines.dropFirst() {
            if let v = tagValue(line, "#EXTINF") {
                let durationText = v.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                guard let d = Double(durationText.trimmingCharacters(in: .whitespaces)), d.isFinite, d >= 0 else {
                    throw NexusError.invalidArgument("malformed EXTINF duration")
                }
                pendingDuration = d
            } else if let v = tagValue(line, "#EXT-X-BYTERANGE") {
                pendingRange = try parseByteRange(v)
            } else if let v = tagValue(line, "#EXT-X-MAP") {
                let a = HLSAttributeList(parsing: v)
                guard let uri = a["URI"] else { throw NexusError.invalidArgument("EXT-X-MAP without URI") }
                let url = try MediaURLPolicy.resolve(uri, against: baseURL)
                var range: ByteRange?
                if let r = a["BYTERANGE"] {
                    let parsed = try parseByteRange(Substring(r))
                    range = try makeRange(length: parsed.length, offset: parsed.offset ?? 0)
                }
                currentMap = HLSMap(url: url, byteRange: range)
            } else if let v = tagValue(line, "#EXT-X-KEY") {
                try checkKeyTag(HLSAttributeList(parsing: v), tag: "EXT-X-KEY")
            } else if let v = tagValue(line, "#EXT-X-SESSION-KEY") {
                try checkKeyTag(HLSAttributeList(parsing: v), tag: "EXT-X-SESSION-KEY")
            } else if line == "#EXT-X-DISCONTINUITY" {
                pendingDiscontinuity = true
            } else if line == "#EXT-X-ENDLIST" {
                hasEndList = true
            } else if let v = tagValue(line, "#EXT-X-TARGETDURATION") {
                targetDuration = Double(v.trimmingCharacters(in: .whitespaces))
            } else if let v = tagValue(line, "#EXT-X-MEDIA-SEQUENCE") {
                mediaSequence = Int(v.trimmingCharacters(in: .whitespaces)) ?? 0
            } else if let v = tagValue(line, "#EXT-X-PLAYLIST-TYPE") {
                playlistType = v.trimmingCharacters(in: .whitespaces).uppercased()
            } else if line.hasPrefix("#") {
                continue
            } else {
                let url = try MediaURLPolicy.resolve(String(line), against: baseURL)
                var range: ByteRange?
                if let r = pendingRange {
                    let offset = r.offset ?? lastRangeEnd[url] ?? 0
                    let made = try makeRange(length: r.length, offset: offset)
                    lastRangeEnd[url] = made.end + 1
                    range = made
                }
                segments.append(HLSSegment(url: url, duration: pendingDuration ?? 0, byteRange: range,
                                           map: currentMap, discontinuity: pendingDiscontinuity,
                                           sequenceNumber: mediaSequence + segments.count))
                guard segments.count <= MediaLimits.maxSegments else {
                    throw NexusError.unsupported("more than \(MediaLimits.maxSegments) segments")
                }
                pendingDuration = nil
                pendingRange = nil
                pendingDiscontinuity = false
            }
        }

        guard hasEndList || playlistType == "VOD" else { throw NexusError.unsupported("live streams") }
        guard !segments.isEmpty else { throw NexusError.invalidArgument("HLS media playlist has no segments") }
        return HLSMediaPlaylist(targetDuration: targetDuration, mediaSequence: mediaSequence,
                                playlistType: playlistType, hasEndList: hasEndList, segments: segments)
    }

    /// `<length>[@<offset>]`.
    static func parseByteRange(_ text: Substring) throws -> (length: Int64, offset: Int64?) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "@", maxSplits: 1)
        guard let first = parts.first, let length = Int64(first), length > 0 else {
            throw NexusError.invalidArgument("malformed BYTERANGE")
        }
        if parts.count == 2 {
            guard let offset = Int64(parts[1]), offset >= 0 else {
                throw NexusError.invalidArgument("malformed BYTERANGE offset")
            }
            return (length, offset)
        }
        return (length, nil)
    }

    private static func makeRange(length: Int64, offset: Int64) throws -> ByteRange {
        let (end, overflow) = offset.addingReportingOverflow(length - 1)
        guard !overflow else { throw NexusError.invalidArgument("BYTERANGE overflow") }
        return ByteRange(start: offset, end: end)
    }
}
