import Foundation
import NexusCore

/// Builds ``NexusCore/MediaVariant`` values from parsed manifests.
enum MediaVariantFactory {
    // MARK: Direct files

    static func direct(url: URL, kind: MediaKind, mimeType: String?) -> MediaVariant {
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty {
            ext = (FilenameSanitizer.ensureExtension("media", mimeType: mimeType) as NSString).pathExtension
        }
        if ext.isEmpty { ext = kind == .directAudio ? "m4a" : "mp4" }
        return MediaVariant(id: "direct", kind: kind, url: url, outputExtension: ext,
                            label: "Original file (\(ext.uppercased()))")
    }

    // MARK: HLS

    static func hlsMedia(_ playlist: HLSMediaPlaylist, url: URL) -> MediaVariant {
        let ext = playlist.usesFragmentedMP4 ? "mp4" : "ts"
        let duration = playlist.totalDuration
        return MediaVariant(id: "hls-media", kind: .hls, url: url, durationSeconds: duration,
                            estimatedSizeBytes: playlist.declaredByteSize, outputExtension: ext,
                            label: "One quality only" + (duration > 0 ? " · \(Formatting.duration(duration))" : ""))
    }

    /// Variants of a master playlist. `probe` is the parsed media playlist of one variant (used for
    /// duration and container type, which are uniform across a master in practice).
    static func hlsMaster(_ master: HLSMasterPlaylist, probe: HLSMediaPlaylist?) -> [MediaVariant] {
        var seen = Set<String>()
        var result: [MediaVariant] = []
        let fmp4 = probe?.usesFragmentedMP4 ?? false
        let duration = probe?.totalDuration
        for (i, v) in master.variants.enumerated() {
            let audio = v.audioGroupID.flatMap { master.audioRendition(forGroup: $0) }
            let key = v.url.absoluteString + "|" + (audio?.url?.absoluteString ?? "")
            guard seen.insert(key).inserted else { continue }
            let audioOnly = v.height == nil && isAudioOnly(codecs: v.codecs)
            let ext: String
            if audioOnly {
                ext = fmp4 ? "m4a" : (probe?.segmentExtension == "aac" ? "aac" : "ts")
            } else {
                ext = fmp4 ? "mp4" : "ts"
            }
            result.append(MediaVariant(
                id: "hls-\(i)", kind: .hls, url: v.url, audioURL: audio?.url, width: v.width, height: v.height,
                bandwidth: v.bandwidth ?? v.averageBandwidth, codecs: v.codecs, durationSeconds: duration,
                estimatedSizeBytes: MediaDownloadSupport.estimatedBytes(bandwidth: v.averageBandwidth ?? v.bandwidth,
                                                                        duration: duration),
                outputExtension: ext,
                label: label(height: v.height, bandwidth: v.bandwidth ?? v.averageBandwidth, codecs: v.codecs,
                             audioOnly: audioOnly)))
        }
        return sorted(result)
    }

    // MARK: DASH

    /// Each video representation paired with the best compatible audio representation; audio-only
    /// presentations yield one variant per audio representation.
    static func dashVariants(_ manifest: DASHManifest, manifestURL: URL) -> [MediaVariant] {
        guard let period = manifest.periods.first(where: { !$0.representations.isEmpty }) else { return [] }
        let reps = period.representations
        let videos = reps.filter { $0.contentType == .video }
        let audios = reps.filter { $0.contentType == .audio }
        let duration = manifest.durationSeconds
        if videos.isEmpty {
            return sorted(audios.map { a in
                MediaVariant(id: "dash-\(a.id)", kind: .dash, url: manifestURL, audioRepresentationID: a.id,
                             bandwidth: a.bandwidth, codecs: a.codecs, durationSeconds: duration,
                             estimatedSizeBytes: MediaDownloadSupport.estimatedBytes(bandwidth: a.bandwidth, duration: duration),
                             outputExtension: a.isWebM ? "webm" : "m4a",
                             label: label(height: nil, bandwidth: a.bandwidth, codecs: a.codecs, audioOnly: true))
            })
        }
        return sorted(videos.map { v in
            let audio = bestAudio(for: v, in: audios)
            let bandwidth = (v.bandwidth ?? 0) + (audio?.bandwidth ?? 0)
            let codecs = [v.codecs, audio?.codecs].compactMap { $0 }.joined(separator: ",")
            let webm = v.isWebM && (audio?.isWebM ?? true)
            return MediaVariant(
                id: "dash-\(v.id)" + (audio.map { "+\($0.id)" } ?? ""), kind: .dash, url: manifestURL,
                representationID: v.id, audioRepresentationID: audio?.id, width: v.width, height: v.height,
                bandwidth: bandwidth > 0 ? bandwidth : nil, codecs: codecs.isEmpty ? nil : codecs,
                durationSeconds: duration,
                estimatedSizeBytes: MediaDownloadSupport.estimatedBytes(bandwidth: bandwidth, duration: duration),
                outputExtension: webm ? "webm" : "mp4",
                label: label(height: v.height, bandwidth: bandwidth > 0 ? bandwidth : nil, codecs: v.codecs,
                             audioOnly: false))
        })
    }

    /// Highest-bandwidth audio in the same container family (MP4 vs WebM), else any audio.
    static func bestAudio(for video: DASHRepresentation, in audios: [DASHRepresentation]) -> DASHRepresentation? {
        let compatible = audios.filter { $0.isWebM == video.isWebM }
        let pool = compatible.isEmpty ? audios : compatible
        return pool.max { ($0.bandwidth ?? 0) < ($1.bandwidth ?? 0) }
    }

    // MARK: Labels & ordering

    static func sorted(_ variants: [MediaVariant]) -> [MediaVariant] {
        variants.enumerated().sorted { a, b in
            let ah = a.element.height ?? -1, bh = b.element.height ?? -1
            if ah != bh { return ah > bh }
            let ab = a.element.bandwidth ?? 0, bb = b.element.bandwidth ?? 0
            if ab != bb { return ab > bb }
            return a.offset < b.offset
        }.map(\.element)
    }

    static func isAudioOnly(codecs: String?) -> Bool {
        guard let codecs = codecs?.lowercased(), !codecs.isEmpty else { return false }
        let audioPrefixes = ["mp4a", "opus", "ac-3", "ec-3", "flac", "mp3", "vorbis"]
        return codecs.split(separator: ",").allSatisfy { c in
            let t = c.trimmingCharacters(in: .whitespaces)
            return audioPrefixes.contains(where: t.hasPrefix)
        }
    }

    static func label(height: Int?, bandwidth: Int?, codecs: String?, audioOnly: Bool) -> String {
        var parts: [String] = []
        if audioOnly {
            parts.append("Audio")
        } else if let h = height {
            parts.append("\(h)p")
        } else {
            parts.append("Video")
        }
        if let name = codecName(codecs, audio: audioOnly) { parts.append(name) }
        if let bw = bandwidth, bw > 0 {
            parts.append(bw >= 1_000_000 ? String(format: "%.1f Mbps", Double(bw) / 1_000_000) : "\(bw / 1000) kbps")
        }
        return parts.joined(separator: " · ")
    }

    static func codecName(_ codecs: String?, audio: Bool) -> String? {
        guard let list = codecs?.lowercased() else { return nil }
        let names: [(String, String)] = audio
            ? [("mp4a", "AAC"), ("opus", "Opus"), ("ec-3", "E-AC-3"), ("ac-3", "AC-3"), ("flac", "FLAC")]
            : [("avc", "H.264"), ("hvc", "HEVC"), ("hev", "HEVC"), ("dvh", "Dolby Vision"), ("av01", "AV1"),
               ("vp09", "VP9"), ("vp9", "VP9"), ("vp8", "VP8")]
        for codec in list.split(separator: ",") {
            let c = codec.trimmingCharacters(in: .whitespaces)
            if let match = names.first(where: { c.hasPrefix($0.0) }) { return match.1 }
        }
        return nil
    }
}
