import Foundation
import NexusCore

/// A request that failed decoding or validation. `requestId` is set when the
/// envelope was readable so the response can still be correlated.
public struct BrowserMessageRejection: Error, Sendable, Hashable, CustomStringConvertible {
    public var requestId: String?
    public var reason: String

    public init(requestId: String? = nil, reason: String) {
        self.requestId = requestId
        self.reason = reason
    }

    public var description: String { reason }
}

/// Strict decoding and validation of messages coming from browser extensions.
///
/// Anything that is not explicitly allowed is rejected: unknown message types,
/// unsupported protocol versions, oversized fields, non-network URL schemes,
/// non-allow-listed headers (including `Authorization` and `Cookie`) and control
/// characters in header or cookie values.
public enum BrowserMessageValidator {
    /// Decodes and validates one JSON message.
    public static func decode(_ data: Data) throws -> BrowserRequestMessage {
        guard data.count <= BrowserProtocolLimits.maxMessageBytes else {
            throw BrowserMessageRejection(reason: "message too large")
        }
        let wire: BrowserWireRequest
        do {
            wire = try JSONDecoder().decode(BrowserWireRequest.self, from: data)
        } catch {
            throw BrowserMessageRejection(reason: "malformed message")
        }
        return try validate(wire)
    }

    /// Validates an already decoded wire request.
    public static func validate(_ wire: BrowserWireRequest) throws -> BrowserRequestMessage {
        let requestId = try validatedRequestID(wire.requestId)
        func reject(_ reason: String) -> BrowserMessageRejection {
            BrowserMessageRejection(requestId: requestId, reason: reason)
        }
        guard let version = wire.v else { throw reject("missing protocol version") }
        guard version == BrowserProtocolLimits.protocolVersion else { throw reject("unsupported protocol version \(version)") }
        guard let typeName = wire.type else { throw reject("missing message type") }
        guard let type = BrowserMessageType(rawValue: typeName) else { throw reject("unknown message type") }
        guard let browserName = wire.browser, let browser = BrowserKind(rawValue: browserName) else {
            throw reject("unknown browser")
        }
        let extensionVersion: String?
        do { extensionVersion = try validatedExtensionVersion(wire.extensionVersion) } catch { throw reject("invalid extension version") }

        do {
            let request: BrowserRequest
            switch type {
            case .ping: request = .ping
            case .getConfig: request = .getConfig
            case .openApp: request = .openApp
            case .download:
                request = .download(try validatedDownload(wire, browser: browser, extensionVersion: extensionVersion))
            case .downloadBatch:
                request = .downloadBatch(try validatedBatch(wire))
            case .media:
                request = .media(try validatedMedia(wire))
            }
            return BrowserRequestMessage(version: version, requestId: requestId, browser: browser,
                                         extensionVersion: extensionVersion, request: request)
        } catch let rejection as BrowserMessageRejection {
            throw reject(rejection.reason)
        }
    }

    // MARK: - Message bodies

    static func validatedDownload(_ wire: BrowserWireRequest, browser: BrowserKind,
                                  extensionVersion: String?) throws -> BrowserDownloadRequest {
        guard let raw = wire.url else { throw BrowserMessageRejection(reason: "missing url") }
        let url = try validatedDownloadURL(raw, field: "url")
        let referrer = try optionalContextURL(wire.referrer, field: "referrer")
        let pageURL = try optionalContextURL(wire.pageURL, field: "pageURL")
        let fileName = try validatedFileName(wire.filename)
        let mimeType = try validatedMimeType(wire.mimeType)
        let fileSize = try validatedSize(wire.fileSize)
        let headers = try validatedHeaders(wire.headers)
        let cookies = try validatedCookies(wire.cookies)
        let pageTitle = try validatedTitle(wire.pageTitle)
        return BrowserDownloadRequest(url: url, referrer: referrer, pageURL: pageURL, fileName: fileName,
                                      mimeType: mimeType, fileSize: fileSize, headers: headers, cookies: cookies,
                                      browser: browser, extensionVersion: extensionVersion,
                                      incognito: wire.incognito ?? false, explicit: wire.explicit ?? false,
                                      origin: .nativeMessaging, pageTitle: pageTitle,
                                      siteEngine: (wire.siteEngine ?? false) && (wire.explicit ?? false) ? true : nil)
    }

    static func validatedBatch(_ wire: BrowserWireRequest) throws -> BrowserBatchRequest {
        guard let raw = wire.urls, !raw.isEmpty else { throw BrowserMessageRejection(reason: "missing urls") }
        guard raw.count <= BrowserProtocolLimits.maxBatchURLs else { throw BrowserMessageRejection(reason: "too many urls") }
        var seen = Set<String>()
        var urls: [URL] = []
        var dropped = 0
        for s in raw {
            guard let url = try? validatedDownloadURL(s, field: "urls"), seen.insert(url.absoluteString).inserted else {
                dropped += 1
                continue
            }
            urls.append(url)
        }
        guard !urls.isEmpty else { throw BrowserMessageRejection(reason: "no valid urls") }
        return BrowserBatchRequest(urls: urls,
                                   referrer: try optionalContextURL(wire.referrer, field: "referrer"),
                                   pageURL: try optionalContextURL(wire.pageURL, field: "pageURL"),
                                   incognito: wire.incognito ?? false, droppedCount: dropped)
    }

    static func validatedMedia(_ wire: BrowserWireRequest) throws -> BrowserMediaReport {
        guard let raw = wire.candidates, !raw.isEmpty else { throw BrowserMessageRejection(reason: "missing candidates") }
        guard raw.count <= BrowserProtocolLimits.maxMediaCandidates else {
            throw BrowserMessageRejection(reason: "too many media candidates")
        }
        let pageURL = try optionalContextURL(wire.pageURL, field: "pageURL")
        let title = try validatedTitle(wire.pageTitle)
        var candidates: [MediaCandidate] = []
        var seen = Set<String>()
        for c in raw {
            guard let s = c.url, let url = try? validatedDownloadURL(s, field: "candidate"),
                  seen.insert(url.absoluteString).inserted else { continue }
            let mime: String? = try? validatedMimeType(c.mime)
            let size: Int64? = try? validatedSize(c.size)
            candidates.append(MediaCandidate(url: url, kind: mediaKind(url: url, mimeType: mime),
                                             mimeType: mime, pageURL: pageURL, pageTitle: title,
                                             sizeBytes: size))
        }
        guard !candidates.isEmpty else { throw BrowserMessageRejection(reason: "no valid media candidates") }
        return BrowserMediaReport(pageURL: pageURL, pageTitle: title, candidates: candidates)
    }

    // MARK: - Field validation

    /// Validates an absolute http/https/ftp URL (no scheme inference).
    public static func validatedDownloadURL(_ raw: String, field: String) throws -> URL {
        guard raw.utf8.count <= BrowserProtocolLimits.maxURLBytes else {
            throw BrowserMessageRejection(reason: "\(field) too long")
        }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else {
            throw BrowserMessageRejection(reason: "invalid \(field)")
        }
        do {
            try URLValidator.validate(url)
        } catch {
            throw BrowserMessageRejection(reason: "invalid \(field)")
        }
        return url
    }

    /// Referrer / page URLs are context only: oversize values are rejected, non-network
    /// values (about:blank, file:, chrome:) are dropped.
    static func optionalContextURL(_ raw: String?, field: String) throws -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        guard raw.utf8.count <= BrowserProtocolLimits.maxURLBytes else {
            throw BrowserMessageRejection(reason: "\(field) too long")
        }
        guard let url = try? validatedDownloadURL(raw, field: field) else { return nil }
        return url.scheme?.lowercased() == "ftp" ? nil : url
    }

    static func validatedRequestID(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:")
        guard !raw.isEmpty, raw.utf8.count <= BrowserProtocolLimits.maxRequestIDBytes,
              raw.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw BrowserMessageRejection(reason: "invalid requestId")
        }
        return raw
    }

    static func validatedExtensionVersion(_ raw: String?) throws -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-+")
        guard raw.utf8.count <= BrowserProtocolLimits.maxExtensionVersionBytes,
              raw.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw BrowserMessageRejection(reason: "invalid extensionVersion")
        }
        return raw
    }

    static func validatedFileName(_ raw: String?) throws -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        guard raw.utf8.count <= BrowserProtocolLimits.maxFileNameBytes else {
            throw BrowserMessageRejection(reason: "filename too long")
        }
        let sanitized = FilenameSanitizer.sanitize(raw, fallback: "")
        return sanitized.isEmpty ? nil : sanitized
    }

    static func validatedMimeType(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.utf8.count <= BrowserProtocolLimits.maxMimeTypeBytes else {
            throw BrowserMessageRejection(reason: "mimeType too long")
        }
        let essence = (trimmed.split(separator: ";", maxSplits: 1).first.map(String.init) ?? trimmed)
            .trimmingCharacters(in: .whitespaces).lowercased()
        let token = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789!#$&^_.+-")
        let parts = essence.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy { token.contains($0) } }) else {
            throw BrowserMessageRejection(reason: "invalid mimeType")
        }
        return essence
    }

    static func validatedSize(_ raw: Int64?) throws -> Int64? {
        guard let raw else { return nil }
        guard raw >= 0, raw <= BrowserProtocolLimits.maxReportedFileSize else {
            throw BrowserMessageRejection(reason: "invalid fileSize")
        }
        return raw
    }

    static func validatedHeaders(_ raw: [String: String]?) throws -> [HTTPHeader] {
        guard let raw, !raw.isEmpty else { return [] }
        guard raw.count <= BrowserProtocolLimits.maxHeaderCount else { throw BrowserMessageRejection(reason: "too many headers") }
        var headers: [HTTPHeader] = []
        for (name, value) in raw {
            guard let canonical = BrowserProtocolLimits.allowedHeaderNames[name.lowercased()] else {
                throw BrowserMessageRejection(reason: "header not allowed")
            }
            guard value.utf8.count <= BrowserProtocolLimits.maxHeaderValueBytes, !containsControlCharacters(value) else {
                throw BrowserMessageRejection(reason: "invalid header value")
            }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            guard !headers.contains(where: { $0.name == canonical }) else { throw BrowserMessageRejection(reason: "duplicate header") }
            headers.append(HTTPHeader(name: canonical, value: trimmed))
        }
        return headers.sorted { $0.name < $1.name }
    }

    static func validatedCookies(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.utf8.count <= BrowserProtocolLimits.maxCookieBytes else {
            throw BrowserMessageRejection(reason: "cookies too large")
        }
        guard !containsControlCharacters(trimmed) else { throw BrowserMessageRejection(reason: "invalid cookies") }
        return trimmed
    }

    static func validatedTitle(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        guard raw.utf8.count <= BrowserProtocolLimits.maxPageTitleBytes else {
            throw BrowserMessageRejection(reason: "pageTitle too long")
        }
        let cleaned = String(String.UnicodeScalarView(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func containsControlCharacters(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Classifies a media URL by MIME type and path extension.
    public static func mediaKind(url: URL, mimeType: String?) -> MediaKind {
        let mime = mimeType?.lowercased() ?? ""
        let ext = url.pathExtension.lowercased()
        if mime.contains("mpegurl") || ext == "m3u8" { return .hls }
        if mime.contains("dash+xml") || ext == "mpd" { return .dash }
        if mime.hasPrefix("audio/") { return .directAudio }
        if mime.isEmpty, ["mp3", "m4a", "aac", "flac", "wav", "ogg", "oga", "opus"].contains(ext) { return .directAudio }
        return .directVideo
    }
}
