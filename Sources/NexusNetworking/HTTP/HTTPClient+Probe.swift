import Foundation
import NexusCore

extension HTTPClient {
    /// Probes a URL without downloading it: size, range support, validators, MIME type and a
    /// sanitized file name.
    ///
    /// Strategy:
    /// 1. `HEAD`. Its result is used as-is only when it has a length and explicitly says
    ///    `Accept-Ranges: none`.
    /// 2. Otherwise (HEAD failed, `405`, no length, or ranges claimed) a `GET` with
    ///    `Range: bytes=0-0` is sent and cancelled right after the response head. A `206` is the
    ///    ground truth for range support (its `Content-Range` total is the size); a `200` means
    ///    ranges are ignored. `Accept-Ranges` alone is only a hint.
    ///
    /// ``RemoteResourceInfo/statusCode`` is the HEAD status when HEAD succeeded, otherwise the
    /// status of the range probe (`206`/`200`).
    /// - Throws: ``NexusError/httpStatus(_:)`` for error statuses, redirect/security errors, and
    ///   transport errors (as ``NexusError``).
    public func probe(_ spec: HTTPRequestSpec) async throws -> RemoteResourceInfo {
        try URLValidator.validate(spec.url)
        var headSpec = spec
        headSpec.method = .head
        headSpec.range = nil
        headSpec.ifRange = nil

        var headResponse: HTTPURLResponse?
        do {
            let transfer = stream(headSpec, bufferLimits: nil, lane: .metadata)
            let response = try await transfer.response()
            transfer.cancel()
            if (200...299).contains(response.statusCode) { headResponse = response }
        } catch let error as NexusError {
            switch error {
            case .cancelled, .insecureRedirect, .tooManyRedirects, .unsupportedScheme, .invalidURL:
                throw error
            default:
                NexusLog.network.debug("HEAD probe failed, falling back to ranged GET: \(error.localizedDescription, privacy: .public)")
            }
        }
        try Task.checkCancellation()

        let headInfo = headResponse.map { HTTPResponseValidator.resourceInfo(from: $0, requestURL: spec.url) }
        if let h = headInfo, let head = headResponse, h.contentLength != nil,
           HTTPResponseValidator.header("Accept-Ranges", in: head)?.lowercased() == "none" {
            return h
        }

        var getSpec = spec
        getSpec.method = .get
        getSpec.range = ByteRange(start: 0, end: 0)
        getSpec.ifRange = nil
        let transfer = stream(getSpec, bufferLimits: StreamBufferLimits(highWaterMark: 64 << 10, lowWaterMark: 0), lane: .metadata)
        defer { transfer.cancel() }
        let response: HTTPURLResponse
        do {
            response = try await transfer.response()
        } catch {
            let e = NexusError.wrap(error)
            if var h = headInfo, e != .cancelled {
                h.acceptsRanges = false
                return h
            }
            throw e
        }

        var info = HTTPResponseValidator.resourceInfo(from: response, requestURL: spec.url)
        switch response.statusCode {
        case 206:
            info.acceptsRanges = true
            if info.contentLength == nil { info.contentLength = headInfo?.contentLength }
        case 416:
            // Empty resource: "bytes */0".
            info.acceptsRanges = true
            if info.contentLength == nil { info.contentLength = headInfo?.contentLength ?? 0 }
        case 200...299:
            info.acceptsRanges = false
            if info.contentLength == nil { info.contentLength = headInfo?.contentLength }
        default:
            if var h = headInfo, !RetryPolicy.retryableHTTPStatusCodes.contains(response.statusCode) {
                h.acceptsRanges = false
                return h
            }
            throw NexusError.httpStatus(response.statusCode)
        }
        if let h = headInfo {
            info.statusCode = h.statusCode
            info.etag = info.etag ?? h.etag
            info.lastModified = info.lastModified ?? h.lastModified
            info.mimeType = info.mimeType ?? h.mimeType
            if let head = headResponse,
               HTTPResponseValidator.header("Content-Disposition", in: response) == nil,
               HTTPResponseValidator.header("Content-Disposition", in: head) != nil {
                info.suggestedFileName = h.suggestedFileName
            }
        }
        return info
    }

    /// Convenience for ``probe(_:)``.
    public func probe(url: URL, headers: [HTTPHeader] = [], cookies: String? = nil,
                      credentials: HTTPCredentials? = nil, userAgent: String? = nil,
                      referrer: URL? = nil) async throws -> RemoteResourceInfo {
        try await probe(HTTPRequestSpec(url: url, headers: headers, cookies: cookies, credentials: credentials,
                                        userAgent: userAgent, referrer: referrer))
    }
}
