import Foundation
import NexusCore

/// Validates and rewrites redirect hops (pure logic, unit-testable; used by ``HTTPClient``'s
/// `willPerformHTTPRedirection` delegate callback).
///
/// - Every hop is checked with ``URLValidator/validateRedirect(from:to:allowInsecure:)``: only
///   http/https targets, and https→http downgrades are blocked unless explicitly allowed.
/// - At most ``maxRedirects`` hops are followed (``NexusError/tooManyRedirects``).
/// - `Authorization` and `Cookie` are removed whenever the target host differs from the host of
///   the original request, and on any downgrade to plain http, so credentials never leak to a
///   third party or over cleartext.
public struct HTTPRedirectPolicy: Sendable, Hashable {
    public var maxRedirects: Int
    public var allowInsecureRedirects: Bool

    /// Headers stripped when the redirect leaves the original host.
    public static let credentialHeaderNames: [String] = ["Authorization", "Cookie"]

    public init(maxRedirects: Int = 10, allowInsecureRedirects: Bool = false) {
        self.maxRedirects = max(0, maxRedirects)
        self.allowInsecureRedirects = allowInsecureRedirects
    }

    /// Returns the request to follow for redirect number `hop` (1-based).
    /// - Parameters:
    ///   - currentURL: URL that answered with the redirect.
    ///   - originalURL: URL of the very first request (credentials belong to its host).
    ///   - proposed: request proposed by URLSession for the new location.
    ///   - credentialHeaders: `Authorization`/`Cookie` values of the original request. URLSession
    ///     drops `Authorization` on every redirect; they are restored for same-host hops.
    /// - Throws: ``NexusError/tooManyRedirects``, ``NexusError/insecureRedirect(from:to:)``,
    ///   ``NexusError/unsupportedScheme(_:)`` or ``NexusError/invalidURL(_:)``.
    public func redirectRequest(from currentURL: URL, originalURL: URL, proposed: URLRequest, hop: Int,
                                credentialHeaders: [String: String] = [:]) throws -> URLRequest {
        guard hop <= maxRedirects else { throw NexusError.tooManyRedirects }
        guard let target = proposed.url else { throw NexusError.invalidURL("redirect without location") }
        try URLValidator.validateRedirect(from: currentURL, to: target, allowInsecure: allowInsecureRedirects)
        try URLValidator.validate(target)
        var request = proposed
        if Self.mustStripCredentials(originalURL: originalURL, currentURL: currentURL, target: target) {
            for name in Self.credentialHeaderNames {
                request.setValue(nil, forHTTPHeaderField: name)
            }
        } else {
            for (name, value) in credentialHeaders
            where Self.credentialHeaderNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                if request.value(forHTTPHeaderField: name) == nil { request.setValue(value, forHTTPHeaderField: name) }
            }
        }
        return request
    }

    /// The credential headers of `request` (input for `credentialHeaders`).
    public static func credentialHeaders(of request: URLRequest) -> [String: String] {
        var out: [String: String] = [:]
        for name in credentialHeaderNames {
            if let v = request.value(forHTTPHeaderField: name) { out[name] = v }
        }
        return out
    }

    /// Whether credential headers must be removed for a hop to `target`.
    public static func mustStripCredentials(originalURL: URL, currentURL: URL, target: URL) -> Bool {
        let originalHost = originalURL.host?.lowercased() ?? ""
        let targetHost = target.host?.lowercased() ?? ""
        if originalHost != targetHost { return true }
        let downgrade = currentURL.scheme?.lowercased() == "https" && target.scheme?.lowercased() == "http"
        return downgrade
    }
}
