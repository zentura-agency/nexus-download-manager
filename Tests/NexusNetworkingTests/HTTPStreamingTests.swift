import Foundation
import os
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusNetworking

@Suite("HTTP streaming", .serialized)
struct HTTPStreamingTests {
    /// Streams 64 MiB through a deliberately slow consumer and checks integrity and buffer metrics.
    static func streamThroughSlowConsumer(bytesPerSecond: Int?, limits: StreamBufferLimits,
                                          sleepEvery: Int, sleepNanos: UInt64) async throws -> StreamBufferMetrics {
        let size = 64 << 20
        let payload = DeterministicData.bytes(count: size, seed: 64)
        return try await withServer { server in
            server.register(path: "/big.bin", data: payload, options: .init(bytesPerSecond: bytesPerSecond))
            let client = makeTestClient(limits: limits)
            let transfer = client.stream(HTTPRequestSpec(url: server.url(for: "/big.bin")))
            let response = try await transfer.response()
            #expect(response.statusCode == 200)
            var offset = 0
            var chunks = 0
            var mismatch = false
            for try await chunk in transfer.body {
                if payload[offset..<(offset + chunk.count)] != chunk { mismatch = true }
                offset += chunk.count
                chunks += 1
                if chunks % sleepEvery == 0 { try await Task.sleep(nanoseconds: sleepNanos) }
            }
            let m = transfer.metrics
            #expect(offset == size)
            #expect(!mismatch)
            #expect(m.totalBytes == Int64(size))
            #expect(m.bufferedBytes == 0)
            #expect(m.pauseCount > 0, "the producer must have been paused")
            return m
        }
    }

    @Test("64 MiB at fast-network speed with a slow consumer: buffered bytes never exceed the high-water mark")
    func backpressureStrict() async throws {
        // Server paced at 96 MiB/s (a fast real network); the consumer is roughly 3× slower.
        let limits = StreamBufferLimits(highWaterMark: 4 << 20, lowWaterMark: 1 << 20)
        let m = try await Self.streamThroughSlowConsumer(bytesPerSecond: 96 << 20, limits: limits,
                                                         sleepEvery: 2, sleepNanos: 2_000_000)
        #expect(m.maxBufferedBytes <= limits.highWaterMark,
                "max buffered \(m.maxBufferedBytes) > high-water \(limits.highWaterMark) (\(m))")
    }

    @Test("64 MiB at full loopback speed with a slow consumer: memory stays bounded")
    func backpressureLoopback() async throws {
        // Unpaced loopback is the worst case (GB/s): in-flight data after a pause can reach several
        // MiB before URLSession's suspend takes effect; the adaptive headroom keeps it bounded.
        let limits = StreamBufferLimits(highWaterMark: 16 << 20, lowWaterMark: 2 << 20)
        let m = try await Self.streamThroughSlowConsumer(bytesPerSecond: nil, limits: limits,
                                                         sleepEvery: 4, sleepNanos: 2_000_000)
        #expect(m.maxBufferedBytes <= 2 * limits.highWaterMark,
                "max buffered \(m.maxBufferedBytes) (\(m))")
    }

    @Test("Cancelling the consumer cancels the transfer")
    func cancellation() async throws {
        let payload = DeterministicData.bytes(count: 8 << 20, seed: 1)
        try await withServer { server in
            server.register(path: "/slow.bin", data: payload, options: .init(bytesPerSecond: 256 * 1024))
            let client = makeTestClient()
            let transfer = client.stream(HTTPRequestSpec(url: server.url(for: "/slow.bin")))
            let consumer = Task { () -> Int in
                var received = 0
                for try await chunk in transfer.body { received += chunk.count }
                return received
            }
            try await Task.sleep(nanoseconds: 400_000_000)
            consumer.cancel()
            let result = await consumer.result
            switch result {
            case .success(let n): Issue.record("expected cancellation, got \(n) bytes")
            case .failure(let error): #expect(NexusError.wrap(error) == .cancelled)
            }
            // The data task is gone shortly after.
            var waited = 0
            while client.activeRequestCount > 0 && waited < 100 {
                try await Task.sleep(nanoseconds: 20_000_000)
                waited += 1
            }
            #expect(client.activeRequestCount == 0)
            // The server stops sending: its connection is closed well before the full body.
            #expect(transfer.metrics.totalBytes < Int64(payload.count))
        }
    }

    @Test("Dropping a stream while it is suspended by backpressure cancels the task")
    func cancelWhileSuspended() async throws {
        try await withServer { server in
            server.register(path: "/held.bin", data: DeterministicData.bytes(count: 32 << 20, seed: 4))
            let client = makeTestClient(limits: StreamBufferLimits(highWaterMark: 1 << 20, lowWaterMark: 256 << 10))
            do {
                let transfer = client.stream(HTTPRequestSpec(url: server.url(for: "/held.bin")))
                _ = try await transfer.response()
                var iterator = transfer.body.makeAsyncIterator()
                _ = try await iterator.next()
                var waited = 0
                while transfer.metrics.pauseCount == 0 && waited < 100 {
                    try await Task.sleep(nanoseconds: 10_000_000)
                    waited += 1
                }
                #expect(transfer.metrics.pauseCount > 0)
            } // stream and iterator dropped here
            var waited = 0
            while client.activeRequestCount > 0 && waited < 200 {
                try await Task.sleep(nanoseconds: 10_000_000)
                waited += 1
            }
            #expect(client.activeRequestCount == 0)
        }
    }

    @Test("Explicit cancel() fails response and body with .cancelled")
    func explicitCancel() async throws {
        try await withServer { server in
            server.register(path: "/s", data: DeterministicData.bytes(count: 1 << 20), options: .init(bytesPerSecond: 64 * 1024))
            let transfer = makeTestClient().stream(HTTPRequestSpec(url: server.url(for: "/s")))
            _ = try await transfer.response()
            transfer.cancel()
            await #expect(throws: NexusError.cancelled) { _ = try await collect(transfer.body) }
        }
    }

    @Test("Ranged GET returns exactly the requested bytes")
    func rangedGet() async throws {
        let payload = DeterministicData.bytes(count: 300_000, seed: 3)
        try await withServer { server in
            server.register(path: "/r.bin", data: payload, options: .init(etag: "\"r1\""))
            let spec = HTTPRequestSpec(url: server.url(for: "/r.bin"), range: ByteRange(start: 1000, end: 200_999), ifRange: "\"r1\"")
            let transfer = makeTestClient().stream(spec)
            let response = try await transfer.response()
            let v = try HTTPResponseValidator.validate(response, for: spec,
                                                       expected: ResourceIdentity(etag: "\"r1\"", lastModified: nil, totalBytes: 300_000))
            #expect(v.statusCode == 206)
            let body = try await collect(transfer.body)
            #expect(body == payload.subdata(in: 1000..<201_000))
            #expect(server.requests(for: "/r.bin").last?.ifRange == "\"r1\"")
        }
    }

    @Test("If-Range mismatch after a server-side change is reported as resourceChanged")
    func ifRangeChanged() async throws {
        try await withServer { server in
            server.register(path: "/c.bin", data: DeterministicData.bytes(count: 50_000, seed: 1), options: .init(etag: "\"a\""))
            server.replaceResource(path: "/c.bin", data: DeterministicData.bytes(count: 60_000, seed: 2), etag: "\"b\"")
            let spec = HTTPRequestSpec(url: server.url(for: "/c.bin"), range: ByteRange(start: 10_000, end: 49_999), ifRange: "\"a\"")
            let transfer = makeTestClient().stream(spec)
            let response = try await transfer.response()
            transfer.cancel()
            #expect(response.statusCode == 200)
            #expect(throws: NexusError.resourceChanged("ETag changed")) {
                try HTTPResponseValidator.validate(response, for: spec,
                                                   expected: ResourceIdentity(etag: "\"a\"", lastModified: nil, totalBytes: 50_000))
            }
        }
    }

    @Test("Redirects are followed and expose the final URL")
    func redirectFollowed() async throws {
        let payload = DeterministicData.bytes(count: 10_000)
        try await withServer { server in
            server.register(path: "/final.bin", data: payload)
            server.register(path: "/hop2", data: Data(), options: .init(redirectTo: "/final.bin", redirectStatus: 307))
            server.register(path: "/hop1", data: Data(), options: .init(redirectTo: server.url(for: "/hop2").absoluteString, redirectStatus: 301))
            let transfer = makeTestClient().stream(HTTPRequestSpec(url: server.url(for: "/hop1")))
            let response = try await transfer.response()
            #expect(response.statusCode == 200)
            #expect(transfer.finalURL.path == "/final.bin")
            #expect(transfer.redirectCount == 2)
            #expect(try await collect(transfer.body) == payload)
        }
    }

    @Test("Cross-host redirect does not leak Cookie or Authorization")
    func crossHostRedirectStripsCredentials() async throws {
        try await withServer { server in
            server.register(path: "/target", data: Data("ok".utf8))
            // Same server, different host name → different host for the client.
            server.register(path: "/start", data: Data(), options: .init(
                redirectTo: server.url(for: "/target", host: "localhost").absoluteString))
            server.register(path: "/same", data: Data(), options: .init(redirectTo: "/target"))
            let client = makeTestClient()
            let creds = HTTPCredentials(user: "u", password: "p")

            let cross = client.stream(HTTPRequestSpec(url: server.url(for: "/start"), cookies: "sid=secret", credentials: creds))
            #expect(try await cross.response().statusCode == 200)
            _ = try await collect(cross.body)
            #expect(server.requests(for: "/start").first?.headers["cookie"] == "sid=secret")
            let crossTarget = try #require(server.requests(for: "/target").last)
            #expect(crossTarget.headers["host"]?.hasPrefix("localhost") == true)
            #expect(crossTarget.headers["cookie"] == nil)
            #expect(crossTarget.headers["authorization"] == nil)

            server.clearLog()
            let same = client.stream(HTTPRequestSpec(url: server.url(for: "/same"), cookies: "sid=secret", credentials: creds))
            _ = try await collect(same.body)
            let sameTarget = try #require(server.requests(for: "/target").last)
            #expect(sameTarget.headers["cookie"] == "sid=secret")
            #expect(sameTarget.headers["authorization"] != nil)
        }
    }

    @Test("Redirect loops end with tooManyRedirects")
    func redirectLoop() async throws {
        try await withServer { server in
            server.register(path: "/loop", data: Data(), options: .init(redirectTo: "/loop"))
            let transfer = makeTestClient().stream(HTTPRequestSpec(url: server.url(for: "/loop")))
            await #expect(throws: NexusError.tooManyRedirects) { _ = try await transfer.response() }
            #expect(server.requests(for: "/loop").count == 11)
        }
    }

    @Test("Scripted 503 with Retry-After, then success")
    func retryAfterStatus() async throws {
        try await withServer { server in
            server.register(path: "/busy", data: Data("done".utf8), options: .init(statusSequence: [503], retryAfter: "3"))
            let client = makeTestClient()
            let first = client.stream(HTTPRequestSpec(url: server.url(for: "/busy")))
            let r1 = try await first.response()
            #expect(r1.statusCode == 503)
            #expect(HTTPResponseValidator.retryAfter(r1) == 3)
            #expect(throws: NexusError.httpStatus(503)) { try HTTPResponseValidator.validateStatus(r1.statusCode, rangeRequested: false) }
            #expect(NexusError.httpStatus(503).isRetryable)
            let (data, r2) = try await client.fetchData(server.url(for: "/busy"), headers: [], maxBytes: 1024)
            #expect(r2.statusCode == 200)
            #expect(data == Data("done".utf8))
        }
    }

    @Test("Connection dropped mid-body surfaces a retryable network error")
    func midBodyFailure() async throws {
        try await withServer { server in
            server.register(path: "/flaky", data: DeterministicData.bytes(count: 1 << 20),
                            options: .init(failAfterBytes: 100_000, failureCount: 1))
            let client = makeTestClient()
            let transfer = client.stream(HTTPRequestSpec(url: server.url(for: "/flaky")))
            do {
                _ = try await collect(transfer.body)
                Issue.record("expected a network error")
            } catch {
                #expect(NexusError.wrap(error).isRetryable)
            }
            let data = try await collect(client.stream(HTTPRequestSpec(url: server.url(for: "/flaky"))).body)
            #expect(data.count == 1 << 20)
        }
    }

    @Test("Required headers and HTTPFetching download(to:)")
    func fetchingAPIs() async throws {
        let payload = DeterministicData.bytes(count: 500_000, seed: 9)
        try await withServer { server in
            server.register(path: "/auth.bin", data: payload, options: .init(
                requiredHeader: .init(name: "X-Token", value: "t0k")))
            let client = makeTestClient()
            await #expect(throws: NexusError.httpStatus(401)) {
                _ = try await client.fetchData(server.url(for: "/auth.bin"), headers: [], maxBytes: 1 << 20)
            }
            await #expect(throws: NexusError.self) {
                _ = try await client.fetchData(server.url(for: "/auth.bin"), headers: [HTTPHeader(name: "X-Token", value: "t0k")],
                                               maxBytes: 1000)
            }
            try await TestPaths.withTempDirectory { dir in
                let dest = dir.appendingPathComponent("out.bin")
                let progress = ProgressRecorder()
                let response = try await client.download(server.url(for: "/auth.bin"),
                                                         headers: [HTTPHeader(name: "X-Token", value: "t0k")],
                                                         to: dest, progress: { progress.record($0) })
                #expect(response.statusCode == 200)
                #expect(try Data(contentsOf: dest) == payload)
                #expect(progress.last == Int64(payload.count))
            }
        }
    }

    @Test("Many concurrent ranged connections to one host")
    func concurrentConnections() async throws {
        let payload = DeterministicData.bytes(count: 4 << 20, seed: 11)
        try await withServer { server in
            server.register(path: "/multi.bin", data: payload, options: .init(bytesPerSecond: 2 << 20))
            let client = makeTestClient()
            let ranges = SegmentPlanner.plan(totalSize: Int64(payload.count), connections: 32, minimumSegmentSize: 64 << 10)
            let parts = try await withThrowingTaskGroup(of: (Int64, Data).self) { group in
                for r in ranges {
                    group.addTask {
                        let t = client.stream(HTTPRequestSpec(url: server.url(for: "/multi.bin"), range: r))
                        _ = try HTTPResponseValidator.validate(try await t.response(), for: t.request)
                        return (r.start, try await collect(t.body))
                    }
                }
                var out: [(Int64, Data)] = []
                for try await p in group { out.append(p) }
                return out
            }
            var assembled = Data()
            for (_, d) in parts.sorted(by: { $0.0 < $1.0 }) { assembled.append(d) }
            #expect(assembled == payload)
            #expect(server.maxConcurrentConnections >= 16)
        }
    }

    @Test("Invalid URLs fail through the stream")
    func invalidURL() async throws {
        let transfer = makeTestClient().stream(HTTPRequestSpec(url: URL(string: "ftp://example.com/x")!))
        await #expect(throws: NexusError.unsupportedScheme("ftp")) { _ = try await transfer.response() }
        let file = makeTestClient().stream(HTTPRequestSpec(url: URL(fileURLWithPath: "/etc/passwd")))
        await #expect(throws: NexusError.self) { _ = try await file.response() }
    }
}

final class ProgressRecorder: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: Int64(0))
    func record(_ v: Int64) { value.withLock { $0 = v } }
    var last: Int64 { value.withLock { $0 } }
}
