import Foundation
import NexusCore

/// Classifies and inspects media URLs (direct files, HLS, MPEG-DASH).
///
/// **Protection policy (mandatory):** `inspect` throws ``NexusError/protectedContent(_:)`` when an
/// HLS playlist declares `EXT-X-KEY`/`EXT-X-SESSION-KEY` with a `METHOD` other than `NONE`
/// (AES-128, SAMPLE-AES, SAMPLE-AES-CTR, FairPlay `skd://`), or when a DASH MPD contains any
/// `ContentProtection` element (Widevine, PlayReady, CENC). For HLS master playlists the media
/// playlist of the best variant (and its audio rendition) is probed so that segment encryption is
/// detected before a download is offered. Protected media is never downloaded or decrypted.
///
/// Live streams (HLS without `EXT-X-ENDLIST`, DASH `type="dynamic"`) throw
/// ``NexusError/unsupported(_:)``.
public struct MediaDetector: MediaInspecting {
    private let fetcher: any HTTPFetching

    /// - Parameter fetcher: HTTP client used for manifests (bounded to ``MediaLimits/maxManifestBytes``).
    public init(fetcher: any HTTPFetching) {
        self.fetcher = fetcher
    }

    public func classify(url: URL, mimeType: String?) -> MediaKind? {
        MediaClassifier.classify(url: url, mimeType: mimeType)
    }

    /// Returns the downloadable variants of `url`, best quality first.
    ///
    /// Direct media files (by extension) are returned as one variant without any network request.
    /// URLs that cannot be classified are fetched (≤ 5 MiB) and sniffed.
    public func inspect(url: URL, headers: [HTTPHeader]) async throws -> [MediaVariant] {
        try MediaURLPolicy.validateNetworkURL(url)
        let loader = ManifestLoader(fetcher: fetcher)
        switch classify(url: url, mimeType: nil) {
        case .directVideo?:
            return [MediaVariantFactory.direct(url: url, kind: .directVideo, mimeType: nil)]
        case .directAudio?:
            return [MediaVariantFactory.direct(url: url, kind: .directAudio, mimeType: nil)]
        case .hls?:
            return try await inspectHLS(try await loader.load(url, headers: headers), headers: headers)
        case .dash?:
            return try inspectDASH(try await loader.load(url, headers: headers))
        case .sitePage?:
            throw NexusError.unsupported("site video pages are read by the site engine")
        case nil:
            let loaded = try await loader.load(url, headers: headers)
            switch MediaClassifier.sniff(loaded.text) ?? MediaClassifier.classify(mimeType: loaded.mimeType) {
            case .hls?: return try await inspectHLS(loaded, headers: headers)
            case .dash?: return try inspectDASH(loaded)
            case .directVideo?: return [MediaVariantFactory.direct(url: url, kind: .directVideo, mimeType: loaded.mimeType)]
            case .directAudio?: return [MediaVariantFactory.direct(url: url, kind: .directAudio, mimeType: loaded.mimeType)]
            case nil, .sitePage?: throw NexusError.unsupported("not a recognized media resource")
            }
        }
    }

    // MARK: - HLS

    private func inspectHLS(_ loaded: LoadedManifest, headers: [HTTPHeader]) async throws -> [MediaVariant] {
        switch try HLSParser.parse(loaded.text, baseURL: loaded.finalURL) {
        case .media(let playlist):
            return [MediaVariantFactory.hlsMedia(playlist, url: loaded.finalURL)]
        case .master(var master):
            // Variants (and renditions) that are not plain http(s) URLs are never offered.
            master.variants.removeAll { (try? MediaURLPolicy.validateNetworkURL($0.url)) == nil }
            master.renditions.removeAll { r in r.url.map { (try? MediaURLPolicy.validateNetworkURL($0)) == nil } ?? false }
            guard !master.variants.isEmpty else { throw NexusError.unsupported("no downloadable HLS variants") }
            var probe: HLSMediaPlaylist?
            if let best = master.bestVariant {
                probe = try await probeMediaPlaylist(best.url, headers: headers)
                if let group = best.audioGroupID, let audioURL = master.audioRendition(forGroup: group)?.url {
                    _ = try await probeMediaPlaylist(audioURL, headers: headers)
                }
            }
            return MediaVariantFactory.hlsMaster(master, probe: probe)
        }
    }

    /// Fetches and parses a media playlist. Protection and live-stream errors propagate; other
    /// failures (network, malformed) only cost the duration/container details and are logged.
    private func probeMediaPlaylist(_ url: URL, headers: [HTTPHeader]) async throws -> HLSMediaPlaylist? {
        do {
            let loaded = try await ManifestLoader(fetcher: fetcher).load(url, headers: headers)
            return try HLSParser.parseMedia(loaded.text, baseURL: loaded.finalURL)
        } catch let error as NexusError {
            switch error {
            case .protectedContent, .unsupported, .cancelled: throw error
            default:
                NexusLog.media.info("HLS probe of \(URLValidator.redacted(url), privacy: .private) failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            NexusLog.media.info("HLS probe failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - DASH

    private func inspectDASH(_ loaded: LoadedManifest) throws -> [MediaVariant] {
        let manifest = try DASHParser.parse(loaded.data, manifestURL: loaded.finalURL)
        let variants = MediaVariantFactory.dashVariants(manifest, manifestURL: loaded.finalURL)
        guard !variants.isEmpty else { throw NexusError.notFound("no audio or video representations in DASH manifest") }
        return variants
    }
}
