import Foundation

/// The parts of yt-dlp's `-J` document Nexus reads. Decoding is tolerant: numbers may arrive as
/// integers, floats or strings, unknown fields are ignored, broken formats are skipped, and a
/// playlist entry that isn't one is kept as nil so the others keep their positions.
struct YtDlpInfo: Decodable, Sendable {
    var type: String?
    var id: String?
    var title: String?
    var extractorKey: String?
    var duration: Double?
    var isLive: Bool?
    var liveStatus: String?
    var thumbnail: String?
    var uploader: String?
    var formats: [YtDlpFormat]
    /// Playlist entries in yt-dlp's order. A place yt-dlp keeps for an entry it couldn't produce
    /// (`null`), or anything else that isn't an entry, is nil: `--playlist-items N` counts those
    /// places too, so an entry's position is its offset + 1.
    var entries: [YtDlpInfo?]?
    var playlistCount: Int?
    /// Flat playlist entries: the video's page (`webpage_url`, else `url`).
    var webpageURL: String?
    var entryURL: String?
    var channel: String?
    /// Single-format results carry the format fields at the top level.
    var topLevelFormat: YtDlpFormat?

    enum CodingKeys: String, CodingKey {
        case type = "_type", id, title, extractorKey = "extractor_key", duration, isLive = "is_live"
        case liveStatus = "live_status", thumbnail, uploader, formats, entries, playlistCount = "playlist_count", url
        case webpageURL = "webpage_url", channel
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.flexibleString(.type)
        id = c.flexibleString(.id)
        title = c.flexibleString(.title)
        extractorKey = c.flexibleString(.extractorKey)
        duration = c.flexibleDouble(.duration)
        isLive = c.flexibleBool(.isLive)
        liveStatus = c.flexibleString(.liveStatus)
        thumbnail = c.flexibleString(.thumbnail)
        uploader = c.flexibleString(.uploader)
        webpageURL = c.flexibleString(.webpageURL)
        entryURL = c.flexibleString(.url)
        channel = c.flexibleString(.channel)
        playlistCount = c.flexibleDouble(.playlistCount).map { Int(clamping: Int64($0)) }
        formats = ((try? c.decodeIfPresent([Failable<YtDlpFormat>].self, forKey: .formats)) ?? nil)?
            .compactMap(\.value) ?? []
        entries = ((try? c.decodeIfPresent([Failable<YtDlpInfo>].self, forKey: .entries)) ?? nil)?
            .map(\.value)
        if formats.isEmpty, c.flexibleString(.url) != nil {
            topLevelFormat = try? YtDlpFormat(from: decoder)
        }
    }
}

/// One entry of `formats[]`.
struct YtDlpFormat: Decodable, Sendable, Hashable {
    var formatID: String
    var ext: String?
    var proto: String?
    var vcodec: String?
    var acodec: String?
    var width: Int?
    var height: Int?
    var fps: Double?
    var tbr: Double?
    var abr: Double?
    var vbr: Double?
    var filesize: Int64?
    var filesizeApprox: Int64?
    var formatNote: String?
    /// `has_drm` is true, or the string "maybe".
    var hasDRM: Bool
    var url: String?
    /// yt-dlp's audio language rank: 10 original, 5 default, -1 other (dubbed), -10 descriptive.
    var languagePreference: Int?

    enum CodingKeys: String, CodingKey {
        case formatID = "format_id", ext, proto = "protocol", vcodec, acodec, width, height, fps, tbr, abr, vbr
        case filesize, filesizeApprox = "filesize_approx", formatNote = "format_note", hasDRM = "has_drm", url
        case languagePreference = "language_preference"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = c.flexibleString(.formatID), !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .formatID, in: c, debugDescription: "missing format_id")
        }
        formatID = id
        ext = c.flexibleString(.ext)?.lowercased()
        proto = c.flexibleString(.proto)?.lowercased()
        vcodec = c.flexibleString(.vcodec)
        acodec = c.flexibleString(.acodec)
        width = c.flexibleDouble(.width).map { Int(clamping: Int64($0)) }
        height = c.flexibleDouble(.height).map { Int(clamping: Int64($0)) }
        fps = c.flexibleDouble(.fps)
        tbr = c.flexibleDouble(.tbr)
        abr = c.flexibleDouble(.abr)
        vbr = c.flexibleDouble(.vbr)
        filesize = c.flexibleDouble(.filesize).map { Int64($0) }
        filesizeApprox = c.flexibleDouble(.filesizeApprox).map { Int64($0) }
        formatNote = c.flexibleString(.formatNote)
        if let flag = c.flexibleBool(.hasDRM) {
            hasDRM = flag
        } else if let text = c.flexibleString(.hasDRM) {
            hasDRM = !text.isEmpty && text.lowercased() != "false"
        } else {
            hasDRM = false
        }
        url = c.flexibleString(.url)
        languagePreference = c.flexibleDouble(.languagePreference).map { Int(clamping: Int64($0)) }
    }
}

/// Decodes an element, or nil when it is malformed (so one bad entry does not fail the document).
struct Failable<T: Decodable & Sendable>: Decodable, Sendable {
    var value: T?
    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}

extension KeyedDecodingContainer {
    func flexibleString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int64.self, forKey: key) { return String(i) }
        return nil
    }

    func flexibleDouble(_ key: Key) -> Double? {
        if let d = try? decodeIfPresent(Double.self, forKey: key), d.isFinite { return d }
        if let s = try? decodeIfPresent(String.self, forKey: key), let d = Double(s), d.isFinite { return d }
        return nil
    }

    func flexibleBool(_ key: Key) -> Bool? {
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        return nil
    }
}
