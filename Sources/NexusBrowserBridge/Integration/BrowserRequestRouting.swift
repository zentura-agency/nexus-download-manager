import Foundation
import NexusCore

/// Decides what the app does with a validated browser download request (pure, unit tested).
///
/// IDM-like behaviour:
/// - HLS/DASH streams, and media the user picked from the in-page "Download this video" panel,
///   open the media pop-up (quality / rendition list).
/// - Requests that arrive through the `nexusdm://` URL scheme always open the download pop-up,
///   because any web page or app can open that URL — the user must confirm.
/// - Other browser downloads open the "Download File Info" pop-up when
///   `showDownloadPrompt` is on, otherwise they are added and started immediately.
/// - Without a UI (headless smoke test), everything is added directly except URL-scheme requests,
///   which are refused rather than started unconfirmed.
public enum BrowserRequestRouting {
    public enum Decision: Equatable, Sendable {
        case mediaPrompt(MediaCandidate)
        case downloadPrompt
        case addImmediately
        case reject(String)
    }

    public static func decide(_ request: BrowserDownloadRequest, mediaKind: MediaKind?, showDownloadPrompt: Bool,
                              uiAvailable: Bool) -> Decision {
        let isStream = mediaKind == .hls || mediaKind == .dash
        let pickedMedia = request.explicit && mediaKind != nil && request.origin == .nativeMessaging
        if uiAvailable, let kind = mediaKind, isStream || pickedMedia {
            return .mediaPrompt(MediaCandidate(url: request.url, kind: kind, mimeType: request.mimeType,
                                               pageURL: request.pageURL ?? request.referrer,
                                               pageTitle: MediaTitle.clean(request.pageTitle, pageURL: request.pageURL ?? request.referrer),
                                               sizeBytes: request.fileSize))
        }
        if request.origin == .urlScheme {
            return uiAvailable ? .downloadPrompt : .reject("confirmation required")
        }
        if uiAvailable && showDownloadPrompt { return .downloadPrompt }
        return .addImmediately
    }
}
