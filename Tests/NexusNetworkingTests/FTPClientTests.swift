import Foundation
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusNetworking

@Suite("FTP client", .serialized)
struct FTPClientTests {
    let payload = DeterministicData.bytes(count: 3 << 20, seed: 21)

    func withFTP<T>(options: FakeFTPServer.Options = .init(), _ body: (FakeFTPServer) async throws -> T) async throws -> T {
        let server = FakeFTPServer(files: ["/pub/file.bin": payload, "/empty.txt": Data()], options: options)
        try await server.start()
        defer { server.stop() }
        return try await body(server)
    }

    let client = FTPClient(configuration: FTPClientConfiguration(timeout: 10, dataTimeout: 10))

    @Test("Anonymous RETR via EPSV with SIZE")
    func retrieveEPSV() async throws {
        try await withFTP { server in
            let transfer = try await client.retrieve(url: server.url("/pub/file.bin"))
            #expect(transfer.totalSize == Int64(payload.count))
            #expect(transfer.offset == 0)
            #expect(try await collect(transfer.body) == payload)
            let commands = server.commands
            #expect(commands.contains("USER anonymous"))
            #expect(commands.contains("TYPE I"))
            #expect(commands.contains("SIZE /pub/file.bin"))
            #expect(commands.contains("EPSV"))
            #expect(!commands.contains("PASV"))
            #expect(commands.contains("RETR /pub/file.bin"))
        }
    }

    @Test("PASV fallback ignores the advertised address and REST resumes")
    func pasvAndRest() async throws {
        var options = FakeFTPServer.Options()
        options.supportsEPSV = false
        try await withFTP(options: options) { server in
            let offset: Int64 = 1_234_567
            let transfer = try await client.retrieve(url: server.url("/pub/file.bin"), offset: offset)
            #expect(transfer.offset == offset)
            let body = try await collect(transfer.body)
            #expect(body == payload.subdata(in: Int(offset)..<payload.count))
            #expect(server.commands.contains("PASV"))
            #expect(server.commands.contains("REST 1234567"))
        }
    }

    @Test("Credentials from the URL, login failure and missing files")
    func credentialsAndErrors() async throws {
        var options = FakeFTPServer.Options()
        options.requiredUser = "alice"
        options.requiredPassword = "s3cret"
        try await withFTP(options: options) { server in
            let ok = try await client.retrieve(url: server.url("/pub/file.bin", user: "alice", password: "s3cret"))
            #expect(try await collect(ok.body).count == payload.count)
            #expect(!server.commands.contains(where: { $0.contains("s3cret") }))

            let explicit = try await client.retrieve(url: server.url("/pub/file.bin"),
                                                     credentials: HTTPCredentials(user: "alice", password: "s3cret"))
            _ = try await collect(explicit.body)

            await #expect(throws: NexusError.network("login: FTP login failed (530)", retryable: false)) {
                _ = try await client.retrieve(url: server.url("/pub/file.bin", user: "alice", password: "wrong"))
            }
            await #expect(throws: NexusError.self) {
                _ = try await client.retrieve(url: server.url("/nope.bin", user: "alice", password: "s3cret"))
            }
        }
    }

    @Test("REST unsupported → rangeNotSupported; probe reports size and resume support")
    func probeAndRest() async throws {
        var options = FakeFTPServer.Options()
        options.supportsREST = false
        try await withFTP(options: options) { server in
            await #expect(throws: NexusError.rangeNotSupported) {
                _ = try await client.retrieve(url: server.url("/pub/file.bin"), offset: 10)
            }
            let info = try await client.probe(url: server.url("/pub/file.bin"))
            #expect(info.contentLength == Int64(payload.count))
            #expect(info.acceptsRanges == false)
            #expect(info.suggestedFileName == "file.bin")
            #expect(info.statusCode == 213)
        }
        try await withFTP { server in
            let info = try await client.probe(url: server.url("/pub/file.bin"))
            #expect(info.acceptsRanges)
            let empty = try await client.retrieve(url: server.url("/empty.txt"))
            #expect(try await collect(empty.body).isEmpty)
        }
    }

    @Test("Slow consumer: FTP body is backpressured; cancellation stops the transfer")
    func backpressureAndCancel() async throws {
        try await withFTP { server in
            let limits = StreamBufferLimits(highWaterMark: 512 << 10, lowWaterMark: 128 << 10)
            let transfer = try await client.retrieve(url: server.url("/pub/file.bin"), bufferLimits: limits)
            var received = 0
            for try await chunk in transfer.body {
                received += chunk.count
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            #expect(received == payload.count)
            #expect(transfer.body.metrics.maxBufferedBytes <= limits.highWaterMark)

            let slow = try await client.retrieve(url: server.url("/pub/file.bin"))
            let consumer = Task {
                var n = 0
                for try await c in slow.body {
                    n += c.count
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                return n
            }
            try await Task.sleep(nanoseconds: 200_000_000)
            consumer.cancel()
            let result = await consumer.result
            if case .success(let n) = result { Issue.record("expected cancellation, received \(n)") }
        }
    }

    @Test("Reply parser handles multi-line replies and rejects garbage")
    func replyParser() throws {
        var parser = FTPReplyParser()
        try parser.append(Data("220-Welcome\r\n220-  more\r\n 220 not the end\r\n220 Ready\r\n331 Password\n".utf8))
        let first = try #require(try parser.next())
        #expect(first.code == 220)
        #expect(first.lines == ["Welcome", "220-  more", " 220 not the end", "Ready"])
        #expect(try parser.next() == FTPReply(code: 331, lines: ["Password"]))
        #expect(try parser.next() == nil)
        try parser.append(Data("xyz\r\n".utf8))
        #expect(throws: NexusError.self) { try parser.next() }

        #expect(FTPPassiveReply.epsvPort(FTPReply(code: 229, lines: ["Entering Extended Passive Mode (|||6446|)"])) == 6446)
        let pasv: UInt16? = FTPPassiveReply.pasvPort(FTPReply(code: 227, lines: ["Entering Passive Mode (192,168,1,2,19,137)"]))
        #expect(pasv == UInt16(5001))
        #expect(FTPPassiveReply.pasvPort(FTPReply(code: 227, lines: ["nonsense"])) == nil)
    }

    @Test("FTP URL validation")
    func urlValidation() throws {
        #expect(throws: NexusError.self) { try FTPClient.target(for: URL(string: "ftp://host/")!) }
        #expect(throws: NexusError.self) { try FTPClient.target(for: URL(string: "ftp://host/dir/")!) }
        #expect(throws: NexusError.self) { try FTPClient.target(for: URL(string: "http://host/file")!) }
        #expect(throws: NexusError.self) { try FTPClient.target(for: URL(string: "ftp://host/a%0D%0ADELE%20x")!) }
        let t = try FTPClient.target(for: URL(string: "ftp://u:p@host:2121/pub/my%20file.iso;type=i")!)
        #expect(t.port == 2121)
        #expect(t.path == "/pub/my file.iso")
        #expect(t.cleanURL.user == nil)
    }
}
