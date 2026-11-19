import Foundation
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusNetworking

@Suite("Probe against LocalHTTPServer", .serialized)
struct HTTPProbeTests {
    let payload = DeterministicData.bytes(count: 100_000, seed: 7)

    @Test("B25: a probe is answered while transfers fill the per-host connection limit")
    func probeNotBlockedByBusyHost() async throws {
        try await withServer { server in
            let big = DeterministicData.bytes(count: 4 << 20, seed: 25)
            server.register(path: "/slow.bin", data: big, options: .init(bytesPerSecond: 16 << 10))
            server.register(path: "/new.bin", data: payload)
            let client = makeTestClient()
            // Fill every transfer connection to this host (the limit is 32).
            var streams: [HTTPByteStream] = []
            for _ in 0..<HTTPClientConfiguration.minimumConnectionsPerHost + 4 {
                let s = client.stream(HTTPRequestSpec(url: server.url(for: "/slow.bin")))
                streams.append(s)
            }
            defer { for s in streams { s.cancel() } }
            try await Task.sleep(nanoseconds: 500_000_000)
            let started = Date()
            let info = try await client.probe(url: server.url(for: "/new.bin"))
            #expect(info.contentLength == Int64(payload.count))
            #expect(Date().timeIntervalSince(started) < 5, "probe waited behind transfers")
        }
    }

    @Test("Range-supported resource: HEAD then 0-0 GET confirms ranges")
    func rangeSupported() async throws {
        try await withServer { server in
            server.register(path: "/file.bin", data: payload, options: .init(
                etag: "\"v1\"", lastModified: "Mon, 01 Jan 2024 00:00:00 GMT", contentType: "application/octet-stream"))
            let client = makeTestClient()
            let info = try await client.probe(url: server.url(for: "/file.bin"))
            #expect(info.contentLength == Int64(payload.count))
            #expect(info.acceptsRanges)
            #expect(info.etag == "\"v1\"")
            #expect(info.lastModified == "Mon, 01 Jan 2024 00:00:00 GMT")
            #expect(info.suggestedFileName == "file.bin")
            #expect(info.statusCode == 200)
            let log = server.requests(for: "/file.bin")
            #expect(log.map(\.method) == ["HEAD", "GET"])
            #expect(log.last?.range == "bytes=0-0")
            #expect(log.last?.status == 206)
            #expect(log.allSatisfy { $0.headers["accept-encoding"] == "identity" })
        }
    }

    @Test("Range-ignoring server is detected even though it advertises Accept-Ranges")
    func rangeIgnored() async throws {
        try await withServer { server in
            server.register(path: "/ignore.bin", data: payload, options: .init(ignoreRange: true))
            let info = try await makeTestClient().probe(url: server.url(for: "/ignore.bin"))
            #expect(info.acceptsRanges == false)
            #expect(info.contentLength == Int64(payload.count))
            #expect(server.requests(for: "/ignore.bin").last?.status == 200)
        }
    }

    @Test("HEAD 405 falls back to a ranged GET")
    func headNotAllowed() async throws {
        try await withServer { server in
            server.register(path: "/nohead.bin", data: payload, options: .init(etag: "\"x\"", headAllowed: false))
            let info = try await makeTestClient().probe(url: server.url(for: "/nohead.bin"))
            #expect(info.acceptsRanges)
            #expect(info.contentLength == Int64(payload.count))
            #expect(info.statusCode == 206)
            #expect(info.etag == "\"x\"")
            #expect(server.requests(for: "/nohead.bin").map(\.status) == [405, 206])
        }
    }

    @Test("Content-Disposition file name is used and sanitized")
    func contentDisposition() async throws {
        try await withServer { server in
            server.register(path: "/dl", data: payload, options: .init(
                contentType: "application/zip",
                contentDisposition: "attachment; filename=\"../report 2024.zip\""))
            let info = try await makeTestClient().probe(url: server.url(for: "/dl"))
            #expect(info.suggestedFileName == "report 2024.zip")
            #expect(info.mimeType == "application/zip")
        }
    }

    @Test("Missing resources and non-ranged servers")
    func errorsAndNoRanges() async throws {
        try await withServer { server in
            await #expect(throws: NexusError.httpStatus(404)) {
                try await makeTestClient().probe(url: server.url(for: "/missing"))
            }
            server.register(path: "/plain", data: payload, options: .init(supportsRanges: false))
            let info = try await makeTestClient().probe(url: server.url(for: "/plain"))
            #expect(info.acceptsRanges == false)
            #expect(info.contentLength == Int64(payload.count))
            // Accept-Ranges: none + length → HEAD is enough.
            #expect(server.requests(for: "/plain").map(\.method) == ["HEAD"])
        }
    }

    @Test("Probe follows redirects and reports the final URL")
    func redirect() async throws {
        try await withServer { server in
            server.register(path: "/real.iso", data: payload)
            server.register(path: "/go", data: Data(), options: .init(redirectTo: "/real.iso"))
            let info = try await makeTestClient().probe(url: server.url(for: "/go"))
            #expect(info.finalURL.path == "/real.iso")
            #expect(info.suggestedFileName == "real.iso")
            #expect(info.contentLength == Int64(payload.count))
        }
    }
}
