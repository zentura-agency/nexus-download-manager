import Foundation
import NexusCore

/// Downloads HLS (`.hls`) downloads for the download engine.
///
/// Flow: decode the ``NexusCore/MediaVariant`` from `item.mediaVariantJSON` (when absent, `item.url`
/// is used and a master playlist resolves to its highest-bandwidth variant), fetch the media
/// playlist (≤ 5 MiB), download all segments with bounded concurrency into the working directory
/// (segments already completed by an earlier attempt are skipped), then concatenate in order:
/// - MPEG-TS: segments are concatenated into `outputURL` (`.ts`).
/// - fMP4 (`EXT-X-MAP`): the init section is written first (and again whenever it changes), then
///   the segments.
///
/// Separate audio rendition (`EXT-X-MEDIA TYPE=AUDIO` with a URI):
/// - fMP4: video and audio tracks are assembled separately and muxed into `outputURL` with
///   ``MediaMuxing``. If muxing fails the tracks are kept as `<name>.video.mp4` / `<name>.audio.m4a`
///   next to the output and a ``NexusError`` naming them is thrown.
/// - MPEG-TS: AVFoundation cannot remux TS, so the video TS is written to `outputURL` and the audio
///   rendition is written alongside as `<name>.audio.<ext>` (`aac`, `ts`, …).
///
/// Encrypted or DRM-protected playlists are rejected by ``HLSParser`` with
/// ``NexusError/protectedContent(_:)``; nothing is ever decrypted. Live playlists are rejected.
public struct HLSDownloadHandler: MediaDownloadHandling {
    private let fetcher: any HTTPFetching
    private let muxer: any MediaMuxing
    private let downloader: SegmentDownloader

    /// - Parameters:
    ///   - fetcher: HTTP client (NexusNetworking.HTTPClient in the app).
    ///   - muxer: muxer for separate fMP4 audio renditions.
    ///   - maxConcurrentSegments: parallel segment downloads (default 4, clamped to 1…16).
    ///   - retryPolicy: per-segment retry policy for transient failures.
    public init(fetcher: any HTTPFetching, muxer: any MediaMuxing = MediaMuxer(),
                maxConcurrentSegments: Int = MediaLimits.defaultSegmentConcurrency,
                retryPolicy: RetryPolicy = .mediaSegments) {
        self.fetcher = fetcher
        self.muxer = muxer
        self.downloader = SegmentDownloader(fetcher: fetcher, concurrency: maxConcurrentSegments, retryPolicy: retryPolicy)
    }

    public func canHandle(_ kind: DownloadKind) -> Bool { kind == .hls }

    public func download(item: DownloadItem, headers: [HTTPHeader], workingDirectory: URL, outputURL: URL,
                         progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        let variant = try MediaDownloadSupport.variant(of: item)
        let requestHeaders = MediaDownloadSupport.requestHeaders(headers, referrer: item.referrer)
        let loader = ManifestLoader(fetcher: fetcher)
        let startURL = variant?.url ?? item.finalURL ?? item.url
        var audioURL = variant?.audioURL
        var bandwidth = variant?.bandwidth
        NexusLog.media.info("HLS download \(item.id.uuidString, privacy: .public): \(URLValidator.redacted(startURL), privacy: .private)")

        let first = try await loader.load(startURL, headers: requestHeaders)
        let video: HLSMediaPlaylist
        switch try HLSParser.parse(first.text, baseURL: first.finalURL) {
        case .media(let playlist):
            video = playlist
        case .master(let master):
            guard let best = master.bestVariant else { throw NexusError.invalidArgument("HLS master playlist has no variants") }
            bandwidth = bandwidth ?? best.bandwidth
            if audioURL == nil, let group = best.audioGroupID {
                audioURL = master.audioRendition(forGroup: group)?.url
            }
            let loaded = try await loader.load(best.url, headers: requestHeaders)
            video = try HLSParser.parseMedia(loaded.text, baseURL: loaded.finalURL)
        }

        var audio: HLSMediaPlaylist?
        if let audioURL {
            let loaded = try await loader.load(audioURL, headers: requestHeaders)
            audio = try HLSParser.parseMedia(loaded.text, baseURL: loaded.finalURL)
        }

        let videoPlan = Self.plan(video, prefix: "v", firstIndex: 0)
        let audioPlan = audio.map { Self.plan($0, prefix: "a", firstIndex: videoPlan.nextIndex) }
        let jobs = videoPlan.jobs + (audioPlan?.jobs ?? [])
        try WorkingDirectory.prepare(workingDirectory, jobs: jobs)

        let fallback = variant?.estimatedSizeBytes
            ?? MediaDownloadSupport.estimatedBytes(bandwidth: bandwidth, duration: video.totalDuration)
        let tracker = SegmentProgressTracker(jobs: jobs, fallbackTotal: fallback, report: progress)
        try await downloader.downloadAll(jobs, headers: requestHeaders, into: workingDirectory, tracker: tracker)
        try Task.checkCancellation()

        try MediaDownloadSupport.ensureParentDirectory(of: outputURL)
        let videoParts = videoPlan.assemblyOrder.map { workingDirectory.appendingPathComponent($0) }
        if let audio, let audioPlan {
            let audioParts = audioPlan.assemblyOrder.map { workingDirectory.appendingPathComponent($0) }
            let audioExt = Self.audioExtension(audio)
            if video.usesFragmentedMP4 {
                let videoFile = workingDirectory.appendingPathComponent("video.mp4")
                let audioFile = workingDirectory.appendingPathComponent("audio.\(audioExt)")
                try FileConcatenator.concatenate(videoParts, to: videoFile)
                try FileConcatenator.concatenate(audioParts, to: audioFile)
                do {
                    try await muxer.mux(videoURL: videoFile, audioURL: audioFile, outputURL: outputURL)
                } catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    throw MediaDownloadSupport.keepSeparateTracks(video: videoFile, videoExtension: "mp4",
                                                                  audio: audioFile, audioExtension: audioExt,
                                                                  outputURL: outputURL, reason: error)
                }
            } else {
                try FileConcatenator.concatenate(videoParts, to: outputURL)
                try FileConcatenator.concatenate(audioParts, to: Self.sidecarAudioURL(for: outputURL, extension: audioExt))
            }
        } else {
            try FileConcatenator.concatenate(videoParts, to: outputURL)
        }

        let final = tracker.current
        progress(final.done, final.done)
        NexusLog.media.info("HLS download \(item.id.uuidString, privacy: .public) assembled (\(jobs.count) files)")
    }

    /// Location of the separate audio rendition written next to a TS output.
    public static func sidecarAudioURL(for outputURL: URL, extension ext: String) -> URL {
        let base = outputURL.deletingPathExtension().lastPathComponent
        return outputURL.deletingLastPathComponent()
            .appendingPathComponent(FilenameSanitizer.sanitize("\(base).audio.\(ext)"))
    }

    static func plan(_ playlist: HLSMediaPlaylist, prefix: String, firstIndex: Int) -> TrackPlan {
        let segments = playlist.segments
        return TrackPlan.make(prefix: prefix, firstIndex: firstIndex, segments: segments.map(\.reference)) { i in
            segments[i].map?.reference
        }
    }

    static func audioExtension(_ playlist: HLSMediaPlaylist) -> String {
        if playlist.usesFragmentedMP4 { return "m4a" }
        let known: Set<String> = ["aac", "mp3", "ac3", "ec3", "ts", "m4a"]
        if let ext = playlist.segmentExtension, known.contains(ext) { return ext }
        return "ts"
    }
}
