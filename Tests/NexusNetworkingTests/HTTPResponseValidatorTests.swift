import Foundation
import NexusCore
import Testing
@testable import NexusNetworking

@Suite("HTTP response validation")
struct HTTPResponseValidatorTests {
    let url = URL(string: "https://example.com/file.bin")!

    @Test("Status codes: 206 required for ranges, 200 means range ignored, 416 and errors fail")
    func statuses() throws {
        try HTTPResponseValidator.validateStatus(200, rangeRequested: false)
        try HTTPResponseValidator.validateStatus(206, rangeRequested: true)
        #expect(throws: NexusError.rangeNotSupported) { try HTTPResponseValidator.validateStatus(200, rangeRequested: true) }
        #expect(throws: NexusError.httpStatus(416)) { try HTTPResponseValidator.validateStatus(416, rangeRequested: true) }
        #expect(throws: NexusError.httpStatus(404)) { try HTTPResponseValidator.validateStatus(404, rangeRequested: false) }
        #expect(throws: NexusError.httpStatus(503)) { try HTTPResponseValidator.validateStatus(503, rangeRequested: true) }
    }

    @Test("Valid 206 with Content-Range")
    func valid206() throws {
        let spec = HTTPRequestSpec(url: url, range: ByteRange(start: 100, end: 199))
        let r = makeResponse(206, headers: ["Content-Range": "bytes 100-199/1000", "Content-Length": "100", "ETag": "\"v1\""])
        let v = try HTTPResponseValidator.validate(r, for: spec, expected: ResourceIdentity(etag: "\"v1\"", lastModified: nil, totalBytes: 1000))
        #expect(v.statusCode == 206)
        #expect(v.totalBytes == 1000)
        #expect(v.contentRange == ContentRange(start: 100, end: 199, total: 1000))
    }

    @Test("Content-Range mismatches are rejected")
    func contentRangeMismatch() {
        let spec = HTTPRequestSpec(url: url, range: ByteRange(start: 100, end: 199))
        #expect(throws: NexusError.invalidContentRange("bytes 0-99/1000")) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "bytes 0-99/1000"]), for: spec)
        }
        #expect(throws: NexusError.invalidContentRange("missing")) {
            try HTTPResponseValidator.validate(makeResponse(206), for: spec)
        }
        #expect(throws: NexusError.invalidContentRange("garbage")) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "garbage"]), for: spec)
        }
        // End beyond the request is invalid; a shorter (still starting at 100) chunk is acceptable.
        #expect(throws: NexusError.self) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "bytes 100-299/1000"]), for: spec)
        }
        #expect(throws: Never.self) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "bytes 100-149/1000"]), for: spec)
        }
        // Content-Length inconsistent with the range.
        #expect(throws: NexusError.self) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "bytes 100-199/1000", "Content-Length": "5"]), for: spec)
        }
    }

    @Test("Total size, ETag or Last-Modified change is detected")
    func resourceChanged() {
        let spec = HTTPRequestSpec(url: url, range: ByteRange(start: 0, end: 9))
        let expected = ResourceIdentity(etag: "\"v1\"", lastModified: "Mon, 01 Jan 2024 00:00:00 GMT", totalBytes: 1000)
        #expect(throws: NexusError.resourceChanged("size changed from 1000 to 2000 bytes")) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "bytes 0-9/2000"]), for: spec, expected: expected)
        }
        #expect(throws: NexusError.resourceChanged("ETag changed")) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "bytes 0-9/1000", "ETag": "\"v2\""]),
                                               for: spec, expected: expected)
        }
        #expect(throws: NexusError.resourceChanged("Last-Modified changed")) {
            try HTTPResponseValidator.validate(makeResponse(206, headers: ["Content-Range": "bytes 0-9/1000",
                                                                           "Last-Modified": "Tue, 02 Jan 2024 00:00:00 GMT"]),
                                               for: spec, expected: expected)
        }
        // If-Range mismatch: the server answers 200 with the new entity → resource changed, not "range unsupported".
        #expect(throws: NexusError.resourceChanged("ETag changed")) {
            try HTTPResponseValidator.validate(makeResponse(200, headers: ["Content-Length": "1000", "ETag": "\"v2\""]),
                                               for: spec, expected: expected)
        }
        #expect(throws: NexusError.rangeNotSupported) {
            try HTTPResponseValidator.validate(makeResponse(200, headers: ["Content-Length": "1000", "ETag": "\"v1\""]),
                                               for: spec, expected: expected)
        }
        // Full (non-ranged) response with a different length.
        #expect(throws: NexusError.resourceChanged("size changed from 1000 to 5 bytes")) {
            try HTTPResponseValidator.validate(makeResponse(200, headers: ["Content-Length": "5"]), for: HTTPRequestSpec(url: url),
                                               expected: expected)
        }
    }

    @Test("Weak ETags are never used for If-Range")
    func weakETag() {
        #expect(HTTPResponseValidator.strongETag("W/\"abc\"") == nil)
        #expect(HTTPResponseValidator.strongETag("\"abc\"") == "\"abc\"")
        #expect(HTTPResponseValidator.ifRangeValidator(etag: "W/\"abc\"", lastModified: "Mon, 01 Jan 2024 00:00:00 GMT")
                == "Mon, 01 Jan 2024 00:00:00 GMT")
        #expect(HTTPResponseValidator.ifRangeValidator(etag: "W/\"abc\"", lastModified: nil) == nil)
        #expect(HTTPResponseValidator.ifRangeValidator(etag: "\"abc\"", lastModified: "x") == "\"abc\"")
        // Weak and strong forms of the same tag are not a change.
        #expect(throws: Never.self) {
            try HTTPResponseValidator.detectChange(expected: ResourceIdentity(etag: "W/\"abc\"", lastModified: nil, totalBytes: nil),
                                                   etag: "\"abc\"", lastModified: nil)
        }
    }

    @Test("Resource info extraction with Content-Disposition, MIME and ranges")
    func resourceInfo() {
        let r = makeResponse(206, headers: [
            "Content-Range": "bytes 0-0/4096", "Content-Length": "1", "ETag": "\"e\"",
            "Last-Modified": "Mon, 01 Jan 2024 00:00:00 GMT", "Content-Type": "application/zip; charset=binary",
            "Content-Disposition": "attachment; filename=\"../../evil name.zip\"; filename*=UTF-8''r%C3%A9sum%C3%A9.zip",
        ])
        let info = HTTPResponseValidator.resourceInfo(from: r, requestURL: url)
        #expect(info.contentLength == 4096)
        #expect(info.acceptsRanges)
        #expect(info.etag == "\"e\"")
        #expect(info.mimeType == "application/zip")
        #expect(info.suggestedFileName == "résumé.zip")

        let traversal = makeResponse(200, headers: ["Content-Length": "10", "Content-Disposition": "attachment; filename=\"../../etc/passwd\""])
        let tInfo = HTTPResponseValidator.resourceInfo(from: traversal, requestURL: url)
        #expect(tInfo.suggestedFileName == "passwd")
        #expect(tInfo.acceptsRanges == false)
        #expect(tInfo.contentLength == 10)

        let noName = makeResponse(200, url: "https://example.com/download", headers: ["Content-Type": "application/pdf"])
        #expect(HTTPResponseValidator.resourceInfo(from: noName, requestURL: url).suggestedFileName == "download.pdf")
    }

    @Test("Retry-After parsing (seconds and HTTP-date)")
    func retryAfter() {
        #expect(HTTPResponseValidator.retryAfter(makeResponse(503, headers: ["Retry-After": "120"])) == 120)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let dated = HTTPResponseValidator.retryAfter(makeResponse(429, headers: ["Retry-After": "Tue, 14 Nov 2023 22:13:30 GMT"]), now: now)
        #expect(dated != nil && abs((dated ?? 0) - 10) < 1.5)
        #expect(HTTPResponseValidator.retryAfter(makeResponse(503)) == nil)
        #expect(HTTPResponseValidator.retryAfter(makeResponse(503, headers: ["Retry-After": "soon"])) == nil)
    }
}

@Suite("Proxy configuration")
struct ProxyConfigurationTests {
    @Test("Explicit proxies produce connectionProxyDictionary entries")
    func dictionaries() {
        var settings = ProxySettings()
        settings.kind = .http
        settings.host = "proxy.local"
        settings.port = 3128
        settings.username = "u"
        settings.hasPassword = true
        let http = ProxyConfiguration(settings: settings, password: "pw")
        let dict = http.connectionProxyDictionary
        #expect(dict?[kCFNetworkProxiesHTTPProxy as String] as? String == "proxy.local")
        #expect(dict?[kCFNetworkProxiesHTTPSPort as String] as? Int == 3128)
        #expect(http.credential?.user == "u")
        #expect(!http.description.contains("pw"))

        let socks = ProxyConfiguration(kind: .socks5, host: "127.0.0.1", port: 1080, username: "s", password: "p")
        #expect(socks.connectionProxyDictionary?[kCFNetworkProxiesSOCKSProxy as String] as? String == "127.0.0.1")
        #expect(socks.connectionProxyDictionary?[kCFStreamPropertySOCKSPassword as String] as? String == "p")

        #expect(ProxyConfiguration.system.connectionProxyDictionary == nil)
        #expect(ProxyConfiguration.direct.connectionProxyDictionary?[kCFNetworkProxiesHTTPEnable as String] as? Int == 0)
        // Invalid explicit settings fall back to the system configuration.
        #expect(ProxyConfiguration(kind: .http, host: "", port: 0).connectionProxyDictionary == nil)
        // Password ignored when settings say none is stored.
        settings.hasPassword = false
        #expect(ProxyConfiguration(settings: settings, password: "pw").password == nil)
    }

    @Test("Client configuration from settings")
    func clientConfiguration() {
        var s = AppSettings()
        s.downloads.connectionTimeoutSeconds = 45
        s.resources.maxTotalHTTPConnections = 8
        let c = HTTPClientConfiguration(settings: s, proxy: .direct)
        #expect(c.requestTimeout == 45)
        #expect(c.maxConnectionsPerHost == 32)
        let session = c.makeSessionConfiguration()
        #expect(session.urlCache == nil)
        #expect(session.httpCookieStorage == nil)
        #expect(session.httpShouldSetCookies == false)
        #expect(session.httpMaximumConnectionsPerHost >= 32)
        #expect(session.timeoutIntervalForRequest == 45)
    }
}
