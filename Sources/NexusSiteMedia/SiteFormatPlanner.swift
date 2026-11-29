import Foundation
import NexusCore

/// What the Mac can do with the downloaded tracks.
public struct SitePlannerCapabilities: Sendable, Hashable {
    public var hasFFmpeg: Bool
    /// Prefer H.264/AAC MP4 over VP9/AV1 when both exist at a height.
    public var preferCompatibleMP4: Bool
    public var hasJSRuntime: Bool

    public init(hasFFmpeg: Bool, preferCompatibleMP4: Bool = true, hasJSRuntime: Bool = true) {
        self.hasFFmpeg = hasFFmpeg
        self.preferCompatibleMP4 = preferCompatibleMP4
        self.hasJSRuntime = hasJSRuntime
    }
}

/// Turns yt-dlp's `-J` document into picker rows (pure, fixture-tested).
///
/// - Drops DRM formats (`has_drm` true or "maybe"), storyboards/`mhtml`, formats with neither video
///   nor audio, and protocols other than https, http, m3u8(_native) and http_dash_segments.
/// - Video: one row per height, best codec for the mode (compatible: H.264 then HEVC in MP4; with
///   ffmpeg also VP9/AV1 merged to WebM/MKV). Without ffmpeg, separate video and M4A audio are
///   downloaded side by side and combined by Nexus (AVFoundation); HLS-only muxed streams become a
///   "TS file"; rows that need ffmpeg are shown greyed.
/// - Audio: M4A, MP3 (ffmpeg), Opus (ffmpeg).
/// - Every selection stores exact format IDs plus a semantic fallback (`137+140/bv[…]+ba[…]/b[…]`).
public enum SiteFormatPlanner {
    static let allowedProtocols: Set<String> = ["https", "http", "m3u8_native", "m3u8", "http_dash_segments"]
    public static let needsFFmpegReason = "Needs ffmpeg"

    /// Plans the document `json` for `pageURL`.
    public static func plan(json: Data, pageURL: URL, site: SiteKind, capabilities: SitePlannerCapabilities,
                            engineVersion: String? = nil) throws -> SiteMediaInfo {
        let info: YtDlpInfo
        do {
            info = try JSONDecoder().decode(YtDlpInfo.self, from: json)
        } catch {
            throw NexusError.siteMedia(.unknown, "The site engine returned data Nexus can't read.")
        }
        return try plan(info: info, pageURL: pageURL, site: site, capabilities: capabilities, engineVersion: engineVersion)
    }

    static func plan(info root: YtDlpInfo, pageURL: URL, site: SiteKind, capabilities: SitePlannerCapabilities,
                     engineVersion: String?) throws -> SiteMediaInfo {
        // Multi-item posts (carousels, multi-video tweets): the first item with media.
        var info = root
        var playlistIndex: Int?
        var extraItems = 0
        if root.type == "playlist" || root.entries != nil {
            let entries = root.entries ?? []
            // The offset in the full list is yt-dlp's position (--playlist-items): empty places count.
            guard let index = entries.firstIndex(where: { $0.map { !$0.formats.isEmpty || $0.topLevelFormat != nil } ?? false }),
                  let item = entries[index] else {
                throw NexusError.siteMedia(.noFormats, StderrClassifier.message(for: .noFormats, site: site))
            }
            info = item
            if info.title == nil { info.title = root.title }
            playlistIndex = index + 1
            // An empty place is not another item that could be offered.
            extraItems = max(entries.count(where: { $0 != nil }), root.playlistCount ?? 0) - 1
        }
        let title = cleanTitle(info.title ?? root.title)
        var result = SiteMediaInfo(
            site: site, pageURL: pageURL, title: title, extractorKey: info.extractorKey ?? root.extractorKey,
            durationSeconds: info.duration, thumbnailURL: info.thumbnail.flatMap(httpsURL),
            uploader: info.uploader, additionalItemCount: max(0, extraItems), engineVersion: engineVersion)
        if extraItems > 0 {
            result.notices.append(extraItems == 1 ? "1 more item in this post, coming soon." : "\(extraItems) more items in this post, coming soon.")
        }
        if info.isLive == true || ["is_live", "is_upcoming"].contains(info.liveStatus ?? "") {
            result.isLive = true
            return result
        }

        let all = info.formats.isEmpty ? (info.topLevelFormat.map { [$0] } ?? []) : info.formats
        var drmCount = 0
        var usable: [Candidate] = []
        for (index, format) in all.enumerated() {
            if format.hasDRM { drmCount += 1; continue }
            guard let candidate = Candidate(format, order: index, duration: info.duration) else { continue }
            usable.append(candidate)
        }
        if usable.isEmpty {
            if drmCount > 0 {
                result.isProtected = true
                return result
            }
            throw NexusError.siteMedia(.noFormats, StderrClassifier.message(for: .noFormats, site: site))
        }

        let context = Context(pageURL: pageURL, extractorKey: result.extractorKey, duration: info.duration,
                              engineVersion: engineVersion, playlistIndex: playlistIndex, capabilities: capabilities)
        result.videoRows = videoRows(usable, context)
        result.audioRows = audioRows(usable, context)
        if site == .youtube, !capabilities.hasJSRuntime {
            result.notices.append("Install the JavaScript component for full YouTube quality.")
        }
        if !capabilities.hasFFmpeg, (result.videoRows + result.audioRows).contains(where: { !$0.isAvailable }) {
            result.notices.append("Some choices need the ffmpeg component.")
        }
        return result
    }

    // MARK: - Candidates

    enum VideoCodec { case h264, hevc, vp9, av1, other, unknown }
    enum AudioCodec { case aac, opus, mp3, other, unknown }

    struct Candidate {
        let format: YtDlpFormat
        let order: Int
        let hasVideo: Bool
        let hasAudio: Bool
        let video: VideoCodec
        let audio: AudioCodec
        let isHLS: Bool
        let size: Int64?

        init?(_ f: YtDlpFormat, order: Int, duration: Double?) {
            let ext = f.ext ?? ""
            let note = (f.formatNote ?? "").lowercased()
            if ext == "mhtml" || note.contains("storyboard") { return nil }
            let proto = f.proto ?? ((f.url ?? "").lowercased().hasPrefix("http://") ? "http" : "https")
            guard SiteFormatPlanner.allowedProtocols.contains(proto) else { return nil }
            let vcodec = f.vcodec?.lowercased()
            let acodec = f.acodec?.lowercased()
            if vcodec == nil, acodec == nil, f.height == nil, f.width == nil {
                // No codec or size information (some progressive Facebook/X formats): decide by container.
                let audioExtensions: Set<String> = ["m4a", "mp3", "aac", "ogg", "opus", "oga", "wav", "flac"]
                hasVideo = !audioExtensions.contains(ext)
                hasAudio = true
            } else {
                hasVideo = vcodec != "none" && (vcodec != nil || f.height != nil || f.width != nil)
                // An unknown audio codec next to a video stream means a muxed file.
                hasAudio = acodec != "none" && (acodec != nil || vcodec == nil || hasVideo)
            }
            guard hasVideo || hasAudio else { return nil }
            format = f
            self.order = order
            isHLS = proto.hasPrefix("m3u8")
            video = Self.videoCodec(vcodec, ext: ext)
            audio = Self.audioCodec(acodec, ext: ext)
            if let s = f.filesize ?? f.filesizeApprox, s > 0 {
                size = s
            } else if let tbr = f.tbr, tbr > 0, let duration, duration > 0 {
                size = Int64(tbr * 1000 / 8 * duration)
            } else {
                size = nil
            }
        }

        static func videoCodec(_ codec: String?, ext: String) -> VideoCodec {
            guard let c = codec, !c.isEmpty else { return .unknown }
            if c.hasPrefix("avc") || c.hasPrefix("h264") { return .h264 }
            if c.hasPrefix("hvc1") || c.hasPrefix("hev1") || c.hasPrefix("h265") || c.hasPrefix("hevc") { return .hevc }
            if c.hasPrefix("vp9") || c.hasPrefix("vp09") { return .vp9 }
            if c.hasPrefix("av01") || c.hasPrefix("av1") { return .av1 }
            return .other
        }

        static func audioCodec(_ codec: String?, ext: String) -> AudioCodec {
            guard let c = codec, !c.isEmpty else { return ext == "m4a" ? .aac : .unknown }
            if c.hasPrefix("mp4a") || c.hasPrefix("aac") { return .aac }
            if c.hasPrefix("opus") { return .opus }
            if c.hasPrefix("mp3") { return .mp3 }
            return .other
        }

        var id: String { format.formatID }
        var ext: String { format.ext ?? "mp4" }
        var isVideoOnly: Bool { hasVideo && !hasAudio }
        var isAudioOnly: Bool { hasAudio && !hasVideo }
        var isMuxed: Bool { hasVideo && hasAudio }
        var bitrate: Double { format.tbr ?? format.vbr ?? format.abr ?? 0 }
        /// The resolution class shown to the user. Portrait 1080×1920 is "1080p" (its short side),
        /// and a letterboxed 1920×804 film is "1080p" too, as on YouTube (its long side × 9/16):
        /// by the short side alone it would be "804p", and YouTube's 1440p stream (2560×1072) would
        /// pass for 1080p under "Up to 1080p".
        var displayHeight: Int? {
            guard let w = format.width, let h = format.height, w > 0, h > 0 else { return format.height }
            return SiteFormatPlanner.resolutionClass(width: w, height: h)
        }

        /// DRC (dynamic range compressed) audio variant, e.g. YouTube's "140-drc".
        var isDRC: Bool {
            format.formatID.lowercased().hasSuffix("-drc") || (format.formatNote ?? "").lowercased().contains("drc")
        }

        /// Plays in an MP4 container with AVFoundation (H.264/HEVC; unknown codecs in .mp4 count too).
        var isCompatibleVideo: Bool {
            switch video {
            case .h264, .hevc: return ["mp4", "m4v", "mov"].contains(ext) || isHLS
            case .unknown: return ["mp4", "m4v", "mov"].contains(ext)
            default: return false
            }
        }

        var isM4AAudio: Bool { isAudioOnly && audio == .aac && (ext == "m4a" || ext == "mp4") }

        /// `[vcodec^=avc1]`-style filter for fallbacks.
        var vcodecFilter: String {
            switch video {
            case .h264: return "[vcodec^=avc1]"
            case .hevc: return "[vcodec^=hvc1]"
            case .vp9: return "[vcodec^=vp9]"
            case .av1: return "[vcodec^=av01]"
            default: return ""
            }
        }
    }

    /// max(short side, long side × 9/16), snapped to the usual rung (144…4320) when within 2%.
    static func resolutionClass(width: Int, height: Int) -> Int {
        let short = min(width, height)
        let long = max(width, height)
        let value = max(short, Int((Double(long) * 9.0 / 16.0).rounded()))
        for rung in [144, 240, 360, 480, 540, 576, 720, 1080, 1440, 2160, 2880, 4320] where abs(value - rung) * 50 <= rung {
            return rung
        }
        return value
    }

    /// Audio track order, best first: progressive before HLS, then the original (or default)
    /// language before dubbed or descriptive tracks, then non-DRC, then bitrate. This is the order
    /// yt-dlp's own `ba` uses (`lang` ranks above bitrate), so a dub never wins on a fraction of
    /// a kbps.
    static func betterAudio(_ a: Candidate, _ b: Candidate) -> Bool {
        if a.isHLS != b.isHLS { return !a.isHLS }
        let la = a.format.languagePreference ?? 0
        let lb = b.format.languagePreference ?? 0
        if la != lb { return la > lb }
        if a.isDRC != b.isDRC { return !a.isDRC }
        if a.bitrate != b.bitrate { return a.bitrate > b.bitrate }
        return a.order > b.order
    }

    /// LAME V0 (`--audio-quality 0`) is variable: measured live (2026-11-29) from 139 kbit/s
    /// (YouTube speech) to 241 kbit/s (a 47 kbit/s Facebook source). 192 kbit/s keeps every
    /// measured file within about ±40%; the source track's size was off by up to 5×.
    static let mp3EstimateBitsPerSecond = 192_000.0

    struct Context {
        let pageURL: URL
        let extractorKey: String?
        let duration: Double?
        let engineVersion: String?
        let playlistIndex: Int?
        let capabilities: SitePlannerCapabilities
    }

    // MARK: - Video rows

    struct VideoOption {
        let video: Candidate
        let audio: Candidate?
        let mux: SiteMuxMode
        let merge: String?
        let ext: String
        let isTS: Bool
        let needsFFmpeg: Bool
        /// Lower is better when compatible MP4 is preferred.
        let rank: Int
    }

    static func videoRows(_ usable: [Candidate], _ ctx: Context) -> [SiteFormatRow] {
        let videos = usable.filter(\.hasVideo)
        let audios = usable.filter(\.isAudioOnly)
        let heights = Set(videos.compactMap(\.displayHeight)).sorted(by: >)
        var rows: [SiteFormatRow] = []
        if heights.isEmpty {
            // No resolution information at all (some progressive Facebook/X formats): one "best" row.
            // (Locals aren't named "options": Swift 6.3 resolves the call below to such a local.)
            let candidates = videos.flatMap { options(for: $0, audios: audios, ctx) }
            if let row = makeVideoRow(candidates, height: nil, ctx) { rows.append(row) }
            return rows
        }
        for height in heights {
            let atHeight = videos.filter { $0.displayHeight == height }
            let candidates = atHeight.flatMap { options(for: $0, audios: audios, ctx) }
            if let row = makeVideoRow(candidates, height: height, ctx) { rows.append(row) }
        }
        // Complete files (video and audio) whose resolution the site doesn't report, next to formats
        // that do (Facebook's "sd"/"hd" progressive MP4s, seen live): one row each, best first. They
        // need no ffmpeg, so they keep the page downloadable without it.
        let unsized = videos.filter { $0.displayHeight == nil && $0.isMuxed }.sorted { $0.order > $1.order }
        for v in unsized {
            guard var row = makeVideoRow(options(for: v, audios: audios, ctx), height: nil, ctx) else { continue }
            let id = v.id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
            let name = (1...3).contains(id.count) && id.allSatisfy(\.isLetter) ? id.uppercased() + " (single file)" : "Single file"
            // Rows nobody can tell apart (Instagram lists several unnamed files, seen live): the
            // best one only. Named ones (Facebook's HD and SD) all stay.
            if rows.contains(where: { $0.label == name }) { continue }
            row.id = "v-file-\(id.isEmpty ? String(rows.count) : id)"
            row.variant.id = row.id
            row.label = name
            row.variant.label = name
            rows.append(row)
        }
        return rows
    }

    static func options(for v: Candidate, audios: [Candidate], _ ctx: Context) -> [VideoOption] {
        let ffmpeg = ctx.capabilities.hasFFmpeg
        if v.isMuxed {
            if v.isHLS {
                if ffmpeg {
                    return [VideoOption(video: v, audio: nil, mux: .none, merge: nil, ext: v.ext == "ts" ? "mp4" : v.ext,
                                        isTS: false, needsFFmpeg: false, rank: v.isCompatibleVideo ? 2 : 4)]
                }
                return [VideoOption(video: v, audio: nil, mux: .none, merge: nil, ext: "ts", isTS: true,
                                    needsFFmpeg: false, rank: v.isCompatibleVideo ? 3 : 5)]
            }
            return [VideoOption(video: v, audio: nil, mux: .none, merge: nil, ext: v.ext, isTS: false, needsFFmpeg: false,
                                rank: v.isCompatibleVideo ? (ffmpeg ? 1 : 0) : 4)]
        }
        // Video-only: pair with the best matching audio.
        guard let audio = bestAudio(for: v, audios: audios, ffmpeg: ffmpeg) else {
            // The page has no sound at all (silent clips, e.g. Instagram posts, seen live): offer the
            // video as it is instead of nothing. HLS without ffmpeg stays a .ts file.
            guard audios.isEmpty else { return [] }
            let ts = v.isHLS && !ffmpeg
            return [VideoOption(video: v, audio: nil, mux: .none, merge: nil, ext: ts ? "ts" : (v.ext == "ts" ? "mp4" : v.ext),
                                isTS: ts, needsFFmpeg: false, rank: v.isCompatibleVideo ? 6 : 7)]
        }
        if ffmpeg {
            let merge = mergeFormat(video: v, audio: audio)
            return [VideoOption(video: v, audio: audio, mux: .ffmpeg, merge: merge, ext: merge, isTS: false,
                                needsFFmpeg: false, rank: v.isCompatibleVideo && merge == "mp4" ? 0 : 2)]
        }
        let separable = v.isCompatibleVideo && audio.isM4AAudio && !v.isHLS && !audio.isHLS
        return [VideoOption(video: v, audio: audio, mux: separable ? .avfoundation : .ffmpeg,
                            merge: separable ? nil : mergeFormat(video: v, audio: audio), ext: "mp4", isTS: false,
                            needsFFmpeg: !separable, rank: separable ? 1 : 9)]
    }

    static func bestAudio(for v: Candidate, audios: [Candidate], ffmpeg: Bool) -> Candidate? {
        let better = betterAudio
        let m4a = audios.filter(\.isM4AAudio).sorted(by: better)
        if v.isCompatibleVideo, let best = m4a.first { return best }
        if !v.isCompatibleVideo, let opus = audios.filter({ $0.audio == .opus }).sorted(by: better).first { return opus }
        return audios.sorted(by: better).first
    }

    static func mergeFormat(video: Candidate, audio: Candidate) -> String {
        if video.isCompatibleVideo, audio.audio == .aac { return "mp4" }
        if video.video == .vp9 || video.video == .av1, audio.audio == .opus, video.ext == "webm", audio.ext == "webm" {
            return "webm"
        }
        return "mkv"
    }

    static func makeVideoRow(_ options: [VideoOption], height: Int?, _ ctx: Context) -> SiteFormatRow? {
        guard !options.isEmpty else { return nil }
        let preferCompatible = ctx.capabilities.preferCompatibleMP4 || !ctx.capabilities.hasFFmpeg
        let sorted = options.sorted { a, b in
            if a.needsFFmpeg != b.needsFFmpeg { return !a.needsFFmpeg }
            if preferCompatible, a.rank != b.rank { return a.rank < b.rank }
            let ab = a.video.bitrate + (a.audio?.bitrate ?? 0)
            let bb = b.video.bitrate + (b.audio?.bitrate ?? 0)
            if ab != bb { return ab > bb }
            return a.video.order > b.video.order
        }
        let best = sorted[0]
        let v = best.video
        let realHeight = v.format.height ?? height
        let heightFilter = realHeight.map { "[height<=\($0)]" } ?? ""
        let exact: String
        let fallback: String
        switch best.mux {
        case .none:
            exact = v.id
            fallback = "b\(heightFilter)"
        case .ffmpeg:
            let a = best.audio?.id ?? "ba"
            exact = "\(v.id)+\(a)"
            // `bv` (video-only), not `bv*`: `bv*` also matches formats that already carry audio, so
            // `bv*+ba` can silently pick a low-quality progressive format (seen live on YouTube itag 18).
            if best.merge == "mp4" {
                fallback = "bv\(heightFilter)\(v.vcodecFilter)+ba[ext=m4a]/b\(heightFilter)[ext=mp4]"
            } else {
                fallback = "bv\(heightFilter)+ba/b\(heightFilter)"
            }
        case .avfoundation:
            let a = best.audio?.id ?? "ba"
            exact = "\(v.id),\(a)"
            fallback = "bv\(heightFilter)[ext=mp4]\(v.vcodecFilter),ba[ext=m4a]"
        }
        let selector: String
        if best.mux == .avfoundation {
            let a = best.audio?.id ?? "ba"
            selector = "\(v.id)/bv\(heightFilter)[ext=mp4]\(v.vcodecFilter),\(a)/ba[ext=m4a]"
        } else {
            selector = "\(exact)/\(fallback)"
        }
        let size: Int64? = {
            guard let vs = v.size else { return nil }
            if let a = best.audio { return a.size.map { vs + $0 } ?? vs }
            return vs
        }()
        let label = height.map { "\($0)p" } ?? "Best available"
        var detail = "\(containerName(best.isTS ? "ts" : best.ext)) · \(codecName(v.video))"
        if let fps = v.format.fps, fps > 30.5 { detail += " · \(Int(fps.rounded())) fps" }
        if best.audio == nil, !v.hasAudio { detail += " · no sound" }
        let codecs = [v.format.vcodec, best.audio?.format.acodec ?? (v.isMuxed ? v.format.acodec : nil)]
            .compactMap { $0 }.filter { $0 != "none" }.joined(separator: ",")
        let variant = MediaVariant(
            id: "v-\(height.map(String.init) ?? "best")", kind: .sitePage, url: ctx.pageURL,
            width: v.format.width, height: realHeight, bandwidth: v.format.tbr.map { Int($0 * 1000) },
            codecs: codecs.isEmpty ? nil : codecs, durationSeconds: ctx.duration, estimatedSizeBytes: size,
            outputExtension: best.isTS ? "ts" : best.ext, label: label,
            pageURL: ctx.pageURL, extractorKey: ctx.extractorKey, formatSelector: selector, fallbackSelector: fallback,
            videoFormatID: v.id, audioFormatID: best.audio?.id, mux: best.mux, audioOnly: false,
            mergeFormat: best.mux == .ffmpeg ? best.merge : nil, engineVersion: ctx.engineVersion,
            playlistIndex: ctx.playlistIndex)
        return SiteFormatRow(id: variant.id, mode: .video, label: label, detail: detail, height: height, sizeBytes: size,
                             isAvailable: !best.needsFFmpeg,
                             unavailableReason: best.needsFFmpeg ? needsFFmpegReason : nil, variant: variant)
    }

    // MARK: - Audio rows

    static func audioRows(_ usable: [Candidate], _ ctx: Context) -> [SiteFormatRow] {
        // A page without any sound (silent clips): no audio rows. "ba/b" would fall back to the
        // video-only file and the audio extraction would fail after downloading it.
        guard usable.contains(where: \.hasAudio) else { return [] }
        let ffmpeg = ctx.capabilities.hasFFmpeg
        let audios = usable.filter(\.isAudioOnly)
        let better = betterAudio
        var rows: [SiteFormatRow] = []
        let bestSize = audios.sorted(by: better).first?.size
        // The MP3 is re-encoded, so its size follows its own bitrate, not the source's.
        let mp3Size = ctx.duration.flatMap { $0 > 0 ? Int64($0 * mp3EstimateBitsPerSecond / 8) : nil }

        // M4A
        let m4a = audios.filter { $0.isM4AAudio && (ffmpeg || !$0.isHLS) }.sorted(by: better).first
        if let m4a {
            let kbps = (m4a.format.abr ?? m4a.format.tbr).map { " ~\(Int($0.rounded()))k" } ?? ""
            rows.append(audioRow(id: "a-m4a", label: "M4A (AAC\(kbps))", detail: "M4A · AAC",
                                 selector: "\(m4a.id)/ba[ext=m4a]", fallback: "ba[ext=m4a]", ext: "m4a", convert: nil,
                                 audioID: m4a.id, size: m4a.size, available: true, ctx))
        } else {
            rows.append(audioRow(id: "a-m4a", label: "M4A (AAC, converted)", detail: "M4A · AAC", selector: "ba/b",
                                 fallback: "ba/b", ext: "m4a", convert: "m4a", audioID: nil, size: bestSize,
                                 available: ffmpeg, ctx))
        }
        // MP3 (always converted)
        rows.append(audioRow(id: "a-mp3", label: "MP3 (best, converted)", detail: "MP3", selector: "ba/b", fallback: "ba/b",
                             ext: "mp3", convert: "mp3", audioID: nil, size: mp3Size, available: ffmpeg, ctx))
        // Opus (original stream, extracted from WebM)
        if let opus = audios.filter({ $0.audio == .opus }).sorted(by: better).first {
            rows.append(audioRow(id: "a-opus", label: "Opus (original)", detail: "Opus",
                                 selector: "\(opus.id)/ba[acodec^=opus]", fallback: "ba[acodec^=opus]", ext: "opus",
                                 convert: "opus", audioID: opus.id, size: opus.size, available: ffmpeg, ctx))
        }
        return rows
    }

    static func audioRow(id: String, label: String, detail: String, selector: String, fallback: String, ext: String,
                         convert: String?, audioID: String?, size: Int64?, available: Bool, _ ctx: Context) -> SiteFormatRow {
        let variant = MediaVariant(
            id: id, kind: .sitePage, url: ctx.pageURL, durationSeconds: ctx.duration, estimatedSizeBytes: size,
            outputExtension: ext, label: label, pageURL: ctx.pageURL, extractorKey: ctx.extractorKey,
            formatSelector: selector, fallbackSelector: fallback, audioFormatID: audioID, mux: SiteMuxMode.none,
            audioOnly: true, audioConvert: convert, engineVersion: ctx.engineVersion, playlistIndex: ctx.playlistIndex)
        return SiteFormatRow(id: id, mode: .audio, label: label, detail: detail, sizeBytes: size, isAvailable: available,
                             unavailableReason: available ? nil : needsFFmpegReason, variant: variant)
    }

    // MARK: - Labels

    static func containerName(_ ext: String) -> String {
        switch ext {
        case "mp4", "m4v": return "MP4"
        case "webm": return "WebM"
        case "mkv": return "MKV"
        case "mov": return "MOV"
        case "ts": return "TS file"
        default: return ext.uppercased()
        }
    }

    static func codecName(_ codec: VideoCodec) -> String {
        switch codec {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .vp9: return "VP9"
        case .av1: return "AV1"
        case .other, .unknown: return "Video"
        }
    }

    static func cleanTitle(_ title: String?) -> String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }
        let text = String(String.UnicodeScalarView(t))
        if text.isEmpty { return "Video" }
        return text.count > 300 ? String(text.prefix(300)) : text
    }

    static func httpsURL(_ string: String) -> URL? {
        guard let url = URL(string: string), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }
}
