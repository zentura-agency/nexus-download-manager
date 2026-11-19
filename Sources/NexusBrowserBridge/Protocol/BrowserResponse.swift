import Foundation
import NexusCore

/// Why the app declined a request. On any rejection the extension lets the browser
/// handle the download itself (graceful fallback).
public enum BrowserRejectionReason: String, Codable, Sendable, CaseIterable, Hashable {
    /// Integration disabled for this browser, capture turned off, or private window.
    case disabled
    /// Filtered out by excluded domains/extensions, captured extensions or minimum size.
    case excluded
    /// The request failed validation.
    case invalid
    /// The app accepted the request but could not create the download.
    case error
    /// The native host could not reach the app.
    case appUnavailable = "app-unavailable"
}

/// Capture configuration served to an extension (`getConfig`).
public struct BrowserConfigPayload: Codable, Sendable, Hashable {
    /// Integration enabled for the requesting browser.
    public var enabled: Bool
    public var captureEnabled: Bool
    public var capturedExtensions: [String]
    public var excludedDomains: [String]
    public var excludedExtensions: [String]
    public var minimumCaptureSize: Int64
    public var detectMedia: Bool
    /// Whether the app accepts forwarded cookies (the extension skips reading them otherwise).
    public var acceptCookies: Bool

    public init(enabled: Bool, captureEnabled: Bool, capturedExtensions: [String], excludedDomains: [String],
                excludedExtensions: [String], minimumCaptureSize: Int64, detectMedia: Bool, acceptCookies: Bool) {
        self.enabled = enabled
        self.captureEnabled = captureEnabled
        self.capturedExtensions = capturedExtensions
        self.excludedDomains = excludedDomains
        self.excludedExtensions = excludedExtensions
        self.minimumCaptureSize = minimumCaptureSize
        self.detectMedia = detectMedia
        self.acceptCookies = acceptCookies
    }

    /// Config derived from settings for one browser.
    public init(settings: BrowserSettings, browserEnabled: Bool) {
        self.init(enabled: browserEnabled, captureEnabled: settings.captureEnabled,
                  capturedExtensions: settings.capturedExtensions, excludedDomains: settings.excludedDomains,
                  excludedExtensions: settings.excludedExtensions, minimumCaptureSize: settings.minimumCaptureSize,
                  detectMedia: settings.detectMedia, acceptCookies: settings.acceptCookies)
    }
}

/// Response to a browser request.
public enum BrowserResponse: Sendable, Hashable {
    case pong(appVersion: String)
    case config(BrowserConfigPayload)
    /// Request accepted; carries the created download ids (empty for media/openApp).
    case accepted(downloadIDs: [UUID])
    case rejected(reason: BrowserRejectionReason, message: String?)
    case error(message: String)

    public var typeName: String {
        switch self {
        case .pong: return "pong"
        case .config: return "config"
        case .accepted: return "accepted"
        case .rejected: return "rejected"
        case .error: return "error"
        }
    }
}

/// Envelope of a response. JSON shape (fields present depend on `type`):
///
/// ```json
/// {"v":1,"type":"accepted","requestId":"r1","downloadID":"…","downloadIDs":["…"]}
/// {"v":1,"type":"rejected","requestId":"r1","reason":"excluded","message":"…"}
/// {"v":1,"type":"pong","appVersion":"1.0.0"}
/// {"v":1,"type":"config","config":{"enabled":true,"captureEnabled":true,…}}
/// ```
public struct BrowserResponseMessage: Codable, Sendable, Hashable {
    public var version: Int
    public var requestId: String?
    public var response: BrowserResponse

    public init(version: Int = BrowserProtocolLimits.protocolVersion, requestId: String?, response: BrowserResponse) {
        self.version = version
        self.requestId = requestId
        self.response = response
    }

    enum CodingKeys: String, CodingKey {
        case v, type, requestId, appVersion, config, downloadID, downloadIDs, reason, message
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .v)
        try c.encode(response.typeName, forKey: .type)
        try c.encodeIfPresent(requestId, forKey: .requestId)
        switch response {
        case .pong(let appVersion):
            try c.encode(appVersion, forKey: .appVersion)
        case .config(let config):
            try c.encode(config, forKey: .config)
        case .accepted(let ids):
            try c.encodeIfPresent(ids.first?.uuidString, forKey: .downloadID)
            try c.encode(ids.map(\.uuidString), forKey: .downloadIDs)
        case .rejected(let reason, let message):
            try c.encode(reason, forKey: .reason)
            try c.encodeIfPresent(message, forKey: .message)
        case .error(let message):
            try c.encode(message, forKey: .message)
        }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .v)
        requestId = try c.decodeIfPresent(String.self, forKey: .requestId)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "pong":
            response = .pong(appVersion: try c.decode(String.self, forKey: .appVersion))
        case "config":
            response = .config(try c.decode(BrowserConfigPayload.self, forKey: .config))
        case "accepted":
            let many = try c.decodeIfPresent([String].self, forKey: .downloadIDs)
            let one = try c.decodeIfPresent(String.self, forKey: .downloadID)
            let strings = many ?? one.map { [$0] } ?? []
            response = .accepted(downloadIDs: strings.compactMap(UUID.init(uuidString:)))
        case "rejected":
            response = .rejected(reason: try c.decode(BrowserRejectionReason.self, forKey: .reason),
                                 message: try c.decodeIfPresent(String.self, forKey: .message))
        case "error":
            response = .error(message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown response type")
        }
    }

    /// Compact JSON encoding.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Encodes the response; falls back to a minimal hand-written error document if
    /// encoding fails (it cannot for these value types, but no path may crash).
    public func encodedOrFallback() -> Data {
        if let data = try? encoded() { return data }
        return Data(#"{"v":1,"type":"error","message":"encoding failed"}"#.utf8)
    }

    public static func decode(_ data: Data) throws -> BrowserResponseMessage {
        try JSONDecoder().decode(BrowserResponseMessage.self, from: data)
    }
}
