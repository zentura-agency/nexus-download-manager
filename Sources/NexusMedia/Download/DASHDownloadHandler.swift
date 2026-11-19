import Foundation
import NexusCore

/// Downloads MPEG-DASH (`.dash`) downloads for the download engine.
///
/// The MPD is re-fetched (≤ 5 MiB) and the representations named by the variant
/// (`representationID` for video, `audioRepresentationID` for audio) are resolved into segment URLs
/// (SegmentTemplate/SegmentTimeline/SegmentList/SegmentBase). Init + media segments of each track
/// are downloaded with bounded concurrency and resume support, concatenated per track, and muxed
/// into one `.mp4` with ``MediaMuxing``. A single-track selection (video-only or audio-only) is
/// concatenated straight into `outputURL`.
///
/// If muxing fails the tracks are kept next to the output as `<name>.video.mp4` and
/// `<name>.audio.m4a` (`.webm` for WebM tracks) and a ``NexusError/unsupported(_:)`` naming both
/// files is thrown.
///
/// DRM-protected MPDs (`ContentProtection`) are rejected by ``DASHParser`` with
/// ``NexusError/protectedContent(_:)``; nothing is ever decrypted. Live (`dynamic`) MPDs are rejected.
public struct DASHDownloadHandler: MediaDownloadHandling {
    private let fetcher: any HTTPFetching
    private let muxer: any MediaMuxing
    private let downloader: SegmentDownloader

    /// - Parameters:
    ///   - fetcher: HTTP client (NexusNetworking.HTTPClient in the app).
    ///   - muxer: muxer combining the video and audio tracks.
    ///   - maxConcurrentSegments: parallel segment downloads (default 4, clamped to 1…16).
    ///   - retryPolicy: per-segment retry policy for transient failures.
    public init(fetcher: any HTTPFetching, muxer: any MediaMuxing = MediaMuxer(),
                maxConcurrentSegments: Int = MediaLimits.defaultSegmentConcurrency,
                retryPolicy: RetryPolicy = .mediaSegments) {
        self.fetcher = fetcher
        self.muxer = muxer
        self.downloader = SegmentDownloader(fetcher: fetcher, concurrency: maxConcurrentSegments, retryPolicy: retryPolicy)
    }

    public func canHandle(_ kind: DownloadKind) -> Bool { kind == .dash }

    public func download(item: DownloadItem, headers: [HTTPHeader], workingDirectory: URL, outputURL: URL,
                         progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        let storedVariant = try MediaDownloadSupport.variant(of: item)
        let requestHeaders = MediaDownloadSupport.requestHeaders(headers, referrer: item.referrer)
        let mpdURL = storedVariant?.url ?? item.finalURL ?? item.url
        NexusLog.media.info("DASH download \(item.id.uuidString, privacy: .public): \(URLValidator.redacted(mpdURL), privacy: .private)")

        let loaded = try await ManifestLoader(fetcher: fetcher).load(mpdURL, headers: requestHeaders)
        let manifest = try DASHParser.parse(loaded.data, manifestURL: loaded.finalURL)

        var variant = storedVariant
        if variant?.representationID == nil && variant?.audioRepresentationID == nil {
            variant = MediaVariantFactory.dashVariants(manifest, manifestURL: loaded.finalURL).first
        }
        guard let variant else { throw NexusError.notFound("no downloadable representation in DASH manifest") }

        let videoTrack = try variant.representationID.map { try Self.track(manifest, id: $0) }
        let audioTrack = try variant.audioRepresentationID.map { try Self.track(manifest, id: $0) }

        let videoPlan = videoTrack.map { Self.plan($0.segments, prefix: "v", firstIndex: 0) }
        let audioPlan = audioTrack.map { Self.plan($0.segments, prefix: "a", firstIndex: videoPlan?.nextIndex ?? 0) }
        let jobs = (videoPlan?.jobs ?? []) + (audioPlan?.jobs ?? [])
        guard !jobs.isEmpty else { throw NexusError.notFound("selected DASH representations have no segments") }
        try WorkingDirectory.prepare(workingDirectory, jobs: jobs)

        let bandwidth = (videoTrack?.representation.bandwidth ?? 0) + (audioTrack?.representation.bandwidth ?? 0)
        let fallback = variant.estimatedSizeBytes
            ?? MediaDownloadSupport.estimatedBytes(bandwidth: bandwidth, duration: manifest.durationSeconds)
        let tracker = SegmentProgressTracker(jobs: jobs, fallbackTotal: fallback, report: progress)
        try await downloader.downloadAll(jobs, headers: requestHeaders, into: workingDirectory, tracker: tracker)
        try Task.checkCancellation()

        try MediaDownloadSupport.ensureParentDirectory(of: outputURL)
        func parts(_ plan: TrackPlan) -> [URL] { plan.assemblyOrder.map { workingDirectory.appendingPathComponent($0) } }

        if let videoPlan, let audioPlan, let videoTrack, let audioTrack {
            let videoExt = videoTrack.representation.isWebM ? "webm" : "mp4"
            let audioExt = audioTrack.representation.isWebM ? "webm" : "m4a"
            let videoFile = workingDirectory.appendingPathComponent("video.\(videoExt)")
            let audioFile = workingDirectory.appendingPathComponent("audio.\(audioExt)")
            try FileConcatenator.concatenate(parts(videoPlan), to: videoFile)
            try FileConcatenator.concatenate(parts(audioPlan), to: audioFile)
            do {
                try await muxer.mux(videoURL: videoFile, audioURL: audioFile, outputURL: outputURL)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                NexusLog.media.error("DASH mux failed: \(error.localizedDescription, privacy: .public)")
                throw MediaDownloadSupport.keepSeparateTracks(video: videoFile, videoExtension: videoExt,
                                                              audio: audioFile, audioExtension: audioExt,
                                                              outputURL: outputURL, reason: error)
            }
        } else if let only = videoPlan ?? audioPlan {
            try FileConcatenator.concatenate(parts(only), to: outputURL)
        }

        let final = tracker.current
        progress(final.done, final.done)
        NexusLog.media.info("DASH download \(item.id.uuidString, privacy: .public) assembled (\(jobs.count) files)")
    }

    struct Track {
        var representation: DASHRepresentation
        var segments: DASHResolvedSegments
    }

    /// Resolves representation `id` across all periods into one segment list.
    static func track(_ manifest: DASHManifest, id: String) throws -> Track {
        let reps = manifest.representations(withID: id)
        guard let first = reps.first else { throw NexusError.notFound("DASH representation “\(id)”") }
        var initialization: MediaSegmentReference?
        var media: [MediaSegmentReference] = []
        for (i, rep) in reps.enumerated() {
            let resolved = try DASHSegmentResolver.resolve(rep)
            if i == 0 {
                initialization = resolved.initialization
            } else {
                if case .single = rep.segmentSource {
                    throw NexusError.unsupported("multi-period DASH with one file per period")
                }
                if resolved.initialization != initialization {
                    throw NexusError.unsupported("multi-period DASH with changing initialization segments")
                }
            }
            media += resolved.media
            guard media.count <= MediaLimits.maxSegments else {
                throw NexusError.unsupported("more than \(MediaLimits.maxSegments) segments")
            }
        }
        return Track(representation: first, segments: DASHResolvedSegments(initialization: initialization, media: media))
    }

    static func plan(_ segments: DASHResolvedSegments, prefix: String, firstIndex: Int) -> TrackPlan {
        let initialization = segments.initialization
        if segments.media.isEmpty, let initialization {
            // Initialization-only template (rare): the init file is the whole track.
            return TrackPlan.make(prefix: prefix, firstIndex: firstIndex, segments: [initialization]) { _ in nil }
        }
        return TrackPlan.make(prefix: prefix, firstIndex: firstIndex, segments: segments.media) { _ in initialization }
    }
}
