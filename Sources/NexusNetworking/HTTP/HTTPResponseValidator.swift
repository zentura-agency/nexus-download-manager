import Foundation
import NexusCore

/// Identity of a remote resource captured when a download started; used to detect that the file
/// on the server changed before resuming or adding connections.
public struct ResourceIdentity: Sendable, Hashable, Codable {
    public var etag: String?
    public var lastModified: String?
    public var totalBytes: Int64?

    public init(etag: String?, lastModified: String?, totalBytes: Int64?) {
        self.etag = etag
        self.lastModified = lastModified
        self.totalBytes = totalBytes
    }

    public init(_ info: RemoteResourceInfo) {
        self.init(etag: info.etag, lastModified: info.lastModified, totalBytes: info.contentLength)
    }
}

/// Outcome of validating a response against the request that produced it.
public struct ValidatedHTTPResponse: Sendable, Hashable {
    public var statusCode: Int
    /// Parsed `Content-Range` for `206` responses.
    public var contentRange: ContentRange?
    /// Number of body bytes the server announced (`Content-Length`), if any.
    public var bodyLength: Int64?
    /// Total size of the resource when known (from `Content-Range` or, for `200`, `Content-Length`).
    public var totalBytes: Int64?
    public var etag: String?
    public var lastModified: String?
}

/// Status, `Content-Range`, validator and metadata checks for download responses.
public enum HTTPResponseValidator {
    /// Validates a status code. `2xx` is required; when a range was requested only `206` is
    /// acceptable (a `200` means the server ignored the range).
    /// - Throws: ``NexusError/rangeNotSupported`` (200 to a ranged request) or
    ///   ``NexusError/httpStatus(_:)`` (including 416).
    public static func validateStatus(_ status: Int, rangeRequested: Bool) throws {
        if rangeRequested {
            if status == 206 { return }
            if status == 200 { throw NexusError.rangeNotSupported }
            throw NexusError.httpStatus(status)
        }
        guard (200...299).contains(status), status != 206 else { throw NexusError.httpStatus(status) }
    }

    /// Parses and checks a `Content-Range` header for a `206` response.
    /// - Throws: ``NexusError/invalidContentRange(_:)`` when missing, malformed or not matching the
    ///   requested start/end; ``NexusError/resourceChanged(_:)`` when the total differs from
    ///   `expectedTotal`.
    @discardableResult
    public static func validateContentRange(_ header: String?, requested: ByteRange, expectedTotal: Int64?) throws -> ContentRange {
        guard let header, let cr = ContentRange.parse(header) else {
            throw NexusError.invalidContentRange(header ?? "missing")
        }
        if let expected = expectedTotal, let total = cr.total, expected != total {
            throw NexusError.resourceChanged("size changed from \(expected) to \(total) bytes")
        }
        guard cr.satisfies(requested, expectedTotal: expectedTotal) else {
            throw NexusError.invalidContentRange(header)
        }
        return cr
    }

    /// Full validation of a download response.
    /// - Parameters:
    ///   - response: the HTTP response head.
    ///   - spec: the request that was sent (its ``HTTPRequestSpec/range`` decides 200 vs 206).
    ///   - expected: identity captured when the download started; when present, ETag,
    ///     Last-Modified and total size must match.
    /// - Throws: ``NexusError/resourceChanged(_:)`` when the resource changed (also when a ranged
    ///   request with `If-Range` is answered with `200` and different validators),
    ///   ``NexusError/rangeNotSupported``, ``NexusError/invalidContentRange(_:)`` or
    ///   ``NexusError/httpStatus(_:)``.
    public static func validate(_ response: HTTPURLResponse, for spec: HTTPRequestSpec,
                                expected: ResourceIdentity? = nil) throws -> ValidatedHTTPResponse {
        let status = response.statusCode
        let etag = header("ETag", in: response)
        let lastModified = header("Last-Modified", in: response)
        let bodyLength = contentLength(of: response)

        if let expected, (200...299).contains(status) {
            try detectChange(expected: expected, etag: etag, lastModified: lastModified)
        }
        if spec.range != nil, status == 200, let expected, let total = bodyLength,
           let expectedTotal = expected.totalBytes, total != expectedTotal {
            throw NexusError.resourceChanged("size changed from \(expectedTotal) to \(total) bytes")
        }
        try validateStatus(status, rangeRequested: spec.range != nil)

        var result = ValidatedHTTPResponse(statusCode: status, contentRange: nil, bodyLength: bodyLength,
                                           totalBytes: nil, etag: etag, lastModified: lastModified)
        if let range = spec.range {
            let cr = try validateContentRange(header("Content-Range", in: response), requested: range,
                                              expectedTotal: expected?.totalBytes)
            if let len = bodyLength, let s = cr.start, let e = cr.end, len != e - s + 1 {
                throw NexusError.invalidContentRange("Content-Length \(len) does not match range \(s)-\(e)")
            }
            result.contentRange = cr
            result.totalBytes = cr.total
        } else {
            result.totalBytes = bodyLength
            if let expectedTotal = expected?.totalBytes, let len = bodyLength, len != expectedTotal {
                throw NexusError.resourceChanged("size changed from \(expectedTotal) to \(len) bytes")
            }
        }
        return result
    }

    /// Throws ``NexusError/resourceChanged(_:)`` when a validator present on both sides differs.
    public static func detectChange(expected: ResourceIdentity, etag: String?, lastModified: String?) throws {
        if let old = expected.etag, let new = etag, normalizedETag(old) != normalizedETag(new) {
            throw NexusError.resourceChanged("ETag changed")
        }
        if let old = expected.lastModified, let new = lastModified, old != new {
            throw NexusError.resourceChanged("Last-Modified changed")
        }
    }

    // MARK: Metadata

    /// Extracts ``RemoteResourceInfo`` from a response. For `206` responses the total comes from
    /// `Content-Range` and range support is confirmed; otherwise `Content-Length` and
    /// `Accept-Ranges` (a hint only) are used.
    public static func resourceInfo(from response: HTTPURLResponse, requestURL: URL) -> RemoteResourceInfo {
        let status = response.statusCode
        var length = contentLength(of: response)
        var acceptsRanges = header("Accept-Ranges", in: response)?.lowercased().contains("bytes") ?? false
        if status == 206 || status == 416, let cr = header("Content-Range", in: response).flatMap(ContentRange.parse) {
            length = cr.total
            acceptsRanges = status == 206 || acceptsRanges
        }
        let finalURL = response.url ?? requestURL
        let mime = header("Content-Type", in: response).flatMap(mimeType(from:))
        return RemoteResourceInfo(
            finalURL: finalURL, statusCode: status, contentLength: length, acceptsRanges: acceptsRanges,
            etag: header("ETag", in: response), lastModified: header("Last-Modified", in: response),
            mimeType: mime, suggestedFileName: suggestedFileName(response: response, finalURL: finalURL, mimeType: mime))
    }

    /// File name from `Content-Disposition` (RFC 6266/5987), else from the final URL; sanitized
    /// and given an extension from the MIME type when missing.
    public static func suggestedFileName(response: HTTPURLResponse, finalURL: URL, mimeType: String?) -> String? {
        var name: String?
        if let cd = header("Content-Disposition", in: response),
           let raw = ContentDispositionParser.fileName(from: cd) {
            let sanitized = FilenameSanitizer.sanitize(raw, fallback: "")
            if !sanitized.isEmpty { name = sanitized }
        }
        if name == nil { name = FilenameSanitizer.fileName(from: finalURL) }
        guard let n = name else { return nil }
        return FilenameSanitizer.ensureExtension(n, mimeType: mimeType)
    }

    /// `Content-Length` as Int64 (nil when absent or invalid).
    public static func contentLength(of response: HTTPURLResponse) -> Int64? {
        guard let raw = header("Content-Length", in: response), let v = Int64(raw.trimmingCharacters(in: .whitespaces)),
              v >= 0 else { return nil }
        return v
    }

    /// Case-insensitive header lookup.
    public static func header(_ name: String, in response: HTTPURLResponse) -> String? {
        guard let v = response.value(forHTTPHeaderField: name), !v.isEmpty else { return nil }
        return v
    }

    /// `type/subtype` without parameters, lowercased.
    public static func mimeType(from contentType: String) -> String? {
        let base = contentType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard let b = base, !b.isEmpty else { return nil }
        return b
    }

    // MARK: Validators

    /// Returns the ETag when it is strong; weak (`W/`) ETags are not valid for `If-Range`.
    public static func strongETag(_ etag: String?) -> String? {
        guard let e = etag?.trimmingCharacters(in: .whitespaces), !e.isEmpty else { return nil }
        if e.hasPrefix("W/") || e.hasPrefix("w/") { return nil }
        return e
    }

    /// Validator to send as `If-Range`: the strong ETag, else Last-Modified, else nil.
    public static func ifRangeValidator(etag: String?, lastModified: String?) -> String? {
        if let strong = strongETag(etag) { return strong }
        guard let lm = lastModified?.trimmingCharacters(in: .whitespaces), !lm.isEmpty else { return nil }
        return lm
    }

    /// Retry delay from `Retry-After` (delta-seconds or HTTP-date).
    public static func retryAfter(_ response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        RetryPolicy.parseRetryAfter(header("Retry-After", in: response), now: now)
    }

    private static func normalizedETag(_ etag: String) -> String {
        var e = etag.trimmingCharacters(in: .whitespaces)
        if e.hasPrefix("W/") || e.hasPrefix("w/") { e.removeFirst(2) }
        return e
    }
}
