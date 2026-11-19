import Darwin
import Foundation
import NexusCore
import os
import Testing
@testable import NexusBrowserBridge

/// Records whether the launcher was asked to start the app.
final class RecordingLauncher: AppLaunching, Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    func launchApp() throws { count.withLock { $0 += 1 } }
    var launches: Int { count.withLock { $0 } }
}

@Suite("IPC server and client over a Unix socket", .serialized)
struct IPCTests {
    private static let echo: IPCServer.Handler = { data in Data("echo:".utf8) + data }

    private func makeServer(_ dir: URL, uid: uid_t = getuid(), maxConnections: Int = 16,
                            handler: @escaping IPCServer.Handler = IPCTests.echo) -> IPCServer {
        IPCServer(configuration: IPCServer.Configuration(socketURL: dir.appendingPathComponent("ipc/s.sock"),
                                                         maxConnections: maxConnections, readTimeout: 2,
                                                         allowedUID: uid),
                  handler: handler)
    }

    private func client(_ server: IPCServer, launcher: (any AppLaunching)? = nil) -> IPCClient {
        IPCClient(configuration: IPCClient.Configuration(socketURL: server.configuration.socketURL, connectTimeout: 1,
                                                         responseTimeout: 5, launchTimeout: 0.5, retryInterval: 0.05),
                  launcher: launcher)
    }

    @Test("Round trip, several sequential and concurrent requests")
    func roundTrip() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let server = makeServer(dir)
        try await server.start()
        let c = client(server)
        let reply = try await c.send(Data("hello".utf8))
        #expect(String(decoding: reply, as: UTF8.self) == "echo:hello")
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for i in 0..<12 {
                group.addTask {
                    let r = try await c.send(Data("m\(i)".utf8))
                    return String(decoding: r, as: UTF8.self) == "echo:m\(i)"
                }
            }
            for try await ok in group { #expect(ok) }
        }
        #expect(await server.isRunning)
        await server.stop()
        #expect(!(await server.isRunning))
        #expect(!FileManager.default.fileExists(atPath: server.configuration.socketURL.path))
    }

    @Test("Socket file is 0600 and its directory 0700")
    func permissions() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let server = makeServer(dir)
        try await server.start()
        defer { Task { await server.stop() } }
        var st = stat()
        #expect(lstat(server.configuration.socketURL.path, &st) == 0)
        #expect(st.st_mode & S_IFMT == S_IFSOCK)
        #expect(st.st_mode & 0o777 == 0o600)
        var dst = stat()
        #expect(stat(server.configuration.socketURL.deletingLastPathComponent().path, &dst) == 0)
        #expect(dst.st_mode & 0o777 == 0o700)
        await server.stop()
    }

    @Test("Stale socket is removed at start; a live one is not taken over; non-sockets are refused")
    func staleSocket() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let path = dir.appendingPathComponent("ipc/s.sock").path
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // Leave a bound-but-closed socket behind (simulates a crash).
        let fd = try UnixSocket.makeSocket()
        try UnixSocket.bind(fd, path: path)
        close(fd)
        #expect(UnixSocket.isSocketFile(path) == true)

        let server = makeServer(dir)
        try await server.start()
        #expect(String(decoding: try await client(server).send(Data("x".utf8)), as: UTF8.self) == "echo:x")

        let second = makeServer(dir)
        await #expect(throws: NexusError.self) { try await second.start() }
        await server.stop()

        FileManager.default.createFile(atPath: path, contents: Data("not a socket".utf8))
        await #expect(throws: NexusError.self) { try await makeServer(dir).start() }
    }

    @Test("Peers with a different uid are rejected")
    func peerUID() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let server = makeServer(dir, uid: getuid() &+ 1)
        try await server.start()
        await #expect(throws: (any Error).self) { _ = try await client(server).send(Data("x".utf8)) }
        #expect(await eventually { await server.rejectedPeerCount == 1 })
        await server.stop()

        let accepted = makeServer(dir, uid: getuid())
        try await accepted.start()
        #expect(String(decoding: try await client(accepted).send(Data("y".utf8)), as: UTF8.self) == "echo:y")
        #expect(await accepted.rejectedPeerCount == 0)
        await accepted.stop()
    }

    @Test("Concurrent connections are bounded")
    func connectionLimit() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let server = makeServer(dir, maxConnections: 2)
        try await server.start()
        var idle: [Int32] = []
        for _ in 0..<2 {
            guard case .connected(let fd) = try UnixSocket.connect(path: server.configuration.socketURL.path, timeout: 1) else {
                Issue.record("connect failed")
                return
            }
            idle.append(fd)
        }
        #expect(await eventually { await server.activeConnectionCount == 2 })
        await #expect(throws: (any Error).self) { _ = try await client(server).send(Data("over".utf8)) }
        for fd in idle { close(fd) }
        #expect(await eventually { await server.activeConnectionCount == 0 })
        #expect(String(decoding: try await client(server).send(Data("ok".utf8)), as: UTF8.self) == "echo:ok")
        await server.stop()
    }

    @Test("Oversized and slow requests are dropped")
    func sizeAndTimeouts() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let server = makeServer(dir)
        try await server.start()
        guard case .connected(let fd) = try UnixSocket.connect(path: server.configuration.socketURL.path, timeout: 1) else {
            Issue.record("connect failed")
            return
        }
        let length = UInt32(BrowserProtocolLimits.maxMessageBytes + 1).littleEndian
        try FileDescriptorIO.writeAll(fd, withUnsafeBytes(of: length) { Data($0) }, deadline: MonotonicClock.now() + 1)
        var reader = NativeMessageReader(fileDescriptor: fd)
        #expect(try reader.next(deadline: MonotonicClock.now() + 3) == nil) // server closed the connection
        close(fd)

        guard case .connected(let slow) = try UnixSocket.connect(path: server.configuration.socketURL.path, timeout: 1) else {
            Issue.record("connect failed")
            return
        }
        try FileDescriptorIO.writeAll(slow, Data([5, 0]), deadline: MonotonicClock.now() + 1) // partial header, then silence
        var slowReader = NativeMessageReader(fileDescriptor: slow)
        let start = Date()
        #expect(try slowReader.next(deadline: MonotonicClock.now() + 5) == nil) // closed after the 2 s read timeout
        #expect(Date().timeIntervalSince(start) < 4.5)
        close(slow)
        await server.stop()
    }

    @Test("Client reports an unreachable app and launches it only when allowed")
    func launchBehaviour() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let launcher = RecordingLauncher()
        let c = IPCClient(configuration: IPCClient.Configuration(socketURL: dir.appendingPathComponent("none.sock"),
                                                                 connectTimeout: 0.2, launchTimeout: 0.3, retryInterval: 0.05),
                          launcher: launcher)
        await #expect(throws: NexusError.self) { _ = try await c.send(Data("x".utf8), launchIfNeeded: false) }
        #expect(launcher.launches == 0)
        await #expect(throws: NexusError.self) { _ = try await c.send(Data("x".utf8), launchIfNeeded: true) }
        #expect(launcher.launches == 1)
    }

    @Test("Client connects once the app comes up after launch")
    func launchThenConnect() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let server = makeServer(dir)
        final class StartingLauncher: AppLaunching, Sendable {
            let server: IPCServer
            init(server: IPCServer) { self.server = server }
            func launchApp() throws {
                let server = self.server
                Task.detached {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    try? await server.start()
                }
            }
        }
        let c = IPCClient(configuration: IPCClient.Configuration(socketURL: server.configuration.socketURL, connectTimeout: 0.5,
                                                                 launchTimeout: 5, retryInterval: 0.05),
                          launcher: StartingLauncher(server: server))
        let reply = try await c.send(Data("late".utf8), launchIfNeeded: true)
        #expect(String(decoding: reply, as: UTF8.self) == "echo:late")
        await server.stop()
    }

    @Test("Socket paths longer than sun_path are refused")
    func longPath() async {
        let long = URL(fileURLWithPath: "/tmp/" + String(repeating: "p", count: 120) + "/s.sock")
        let server = IPCServer(configuration: IPCServer.Configuration(socketURL: long), handler: IPCTests.echo)
        await #expect(throws: NexusError.self) { try await server.start() }
    }
}
