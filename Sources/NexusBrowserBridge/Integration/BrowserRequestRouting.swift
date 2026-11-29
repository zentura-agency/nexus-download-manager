import Foundation
import NexusCore

/// Decides what the app does with a validated browser download request (pure, unit tested).
///
/// IDM-like behaviour:
/// - Pages on supported video sites sent on purpose open the site quality picker.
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
        // A page on a named video site (YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn) the user
        // sent on purpose ("Download with Nexus"): the quality picker reads it through the site engine.
        // The user's session (cookies, User-Agent) rides along at runtime only, and only from the
        // extension in a normal (not private) window; the picker uses it only if the user allows it.
        if uiAvailable, request.explicit || request.origin == .urlScheme, let match = SitePageClassifier.classify(request.url) {
            let session = request.origin == .nativeMessaging && !request.incognito
            let userAgent = request.headers.first { $0.name.lowercased() == "user-agent" }?.value
            return .mediaPrompt(MediaCandidate(url: match.canonicalURL, kind: .sitePage, pageURL: match.canonicalURL,
                                               pageTitle: MediaTitle.clean(request.pageTitle, pageURL: match.canonicalURL),
                                               cookieHeader: session ? request.cookies : nil,
                                               userAgent: session ? userAgent : nil))
        }
        // A playlist or channel page on YouTube or Dailymotion sent on purpose: the picker lists its
        // videos. No browser session for lists.
        if uiAvailable, request.explicit || request.origin == .urlScheme, let list = SitePageClassifier.playlist(request.url) {
            return .mediaPrompt(MediaCandidate(url: list.canonicalURL, kind: .sitePage, pageURL: list.canonicalURL,
                                               pageTitle: MediaTitle.clean(request.pageTitle, pageURL: list.canonicalURL)))
        }
        // A page on any other site the user sent to the site engine ("Download this video" on a
        // player that streams in pieces): the picker reads it. Never with the browser session.
        if uiAvailable, request.explicit, request.siteEngine == true, request.origin == .nativeMessaging,
           let page = SitePageClassifier.webPage(request.url) {
            return .mediaPrompt(MediaCandidate(url: page.canonicalURL, kind: .sitePage, pageURL: page.canonicalURL,
                                               pageTitle: MediaTitle.clean(request.pageTitle, pageURL: page.canonicalURL)))
        }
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
