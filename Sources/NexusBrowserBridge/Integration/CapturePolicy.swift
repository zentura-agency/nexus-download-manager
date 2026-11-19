import Foundation
import NexusCore

/// Outcome of evaluating a browser download request against the user's settings.
public enum CaptureDecision: Sendable, Hashable {
    /// Take over the download. The request is returned with cookies removed when the app
    /// does not accept them.
    case accept(BrowserDownloadRequest)
    case reject(BrowserRejectionReason, String)
}

/// Pure capture policy (mirrors `BrowserExtensions/shared/policy.js`, which pre-filters
/// in the browser; the app re-checks everything here).
///
/// - The browser's integration must be enabled.
/// - Automatic captures (`explicit == false`) additionally require
///   ``BrowserSettings/captureEnabled``, a non-private window, download/page/referrer hosts
///   outside ``BrowserSettings/excludedDomains`` (subdomains included), an extension not in
///   ``BrowserSettings/excludedExtensions`` and — when ``BrowserSettings/capturedExtensions``
///   is non-empty — listed there, and a known size ≥ ``BrowserSettings/minimumCaptureSize``
///   (unknown sizes pass).
/// - Explicit requests (context menu, popup, Safari, URL scheme) bypass the capture filters:
///   the user asked for this specific download.
/// - Cookies are kept only when ``BrowserSettings/acceptCookies`` is on.
public enum CapturePolicy {
    public static func evaluate(_ request: BrowserDownloadRequest, settings: BrowserSettings,
                                browserEnabled: Bool) -> CaptureDecision {
        guard browserEnabled else {
            return .reject(.disabled, "\(request.browser.displayName) integration is disabled")
        }
        if !request.explicit {
            guard settings.captureEnabled else { return .reject(.disabled, "download capture is turned off") }
            guard !request.incognito else { return .reject(.disabled, "private windows are not captured") }
            // The download host and the page it was started from are both checked, so
            // excluding a site also covers files it serves from other (CDN) hosts.
            let hosts = [request.url, request.pageURL, request.referrer].compactMap { $0?.host }
            if hosts.contains(where: { URLValidator.host($0, matchesAnyOf: settings.excludedDomains) }) {
                return .reject(.excluded, "domain is excluded")
            }
            let ext = request.fileExtension
            let excluded = Set(settings.excludedExtensions.map(normalizeExtension))
            if let ext, excluded.contains(ext) {
                return .reject(.excluded, "file type is excluded")
            }
            let captured = Set(settings.capturedExtensions.map(normalizeExtension).filter { !$0.isEmpty })
            if !captured.isEmpty {
                guard let ext, captured.contains(ext) else { return .reject(.excluded, "file type is not captured") }
            }
            if settings.minimumCaptureSize > 0, let size = request.fileSize, size < settings.minimumCaptureSize {
                return .reject(.excluded, "file is smaller than the minimum capture size")
            }
        }
        var accepted = request
        if !settings.acceptCookies { accepted.cookies = nil }
        return .accept(accepted)
    }

    static func normalizeExtension(_ ext: String) -> String {
        ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }
}
