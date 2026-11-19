import Darwin
import Foundation
import NexusCore
import Testing
@testable import NexusBrowserBridge

/// Spawns the built `nexus-native-host` executable and talks native messaging to it.
///
/// The executable is resolved next to the test bundle (`.build/<config>/nexus-native-host`);
/// `swift test` builds it together with the tests. If it is missing, run
/// `swift build --product nexus-native-host` first.
@Suite("nexus-native-host end to end", .serialized)
struct NativeHostEndToEndTests {
    static func hostExecutable() -> URL? {
        var candidates: [URL] = []
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            candidates.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("nexus-native-host"))
        }
        if let exe = Bundle.main.executableURL {
            candidates.append(exe.deletingLastPathComponent().appendingPathComponent("nexus-native-host"))
        }
        candidates.append(TestPaths.packageRoot.appendingPathComponent(".build/debug/nexus-native-host"))
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    struct HostProcess {
        let process: Process
        let stdin: FileHandle
        let stdout: FileHandle

        func send(_ request: BrowserWireRequest) throws {
            try NativeMessageWriter(fileDescriptor: stdin.fileDescriptor).write(try request.encoded(), deadline: MonotonicClock.now() + 5)
        }

        func receive() throws -> BrowserResponseMessage? {
            var reader = NativeMessageReader(fileDescriptor: stdout.fileDescriptor)
            guard let data = try reader.next(deadline: MonotonicClock.now() + 15) else { return nil }
            return try BrowserResponseMessage.decode(data)
        }

        /// Closes stdin and waits for a clean exit.
        func finish() async -> Int32? {
            try? stdin.close()
            let deadline = Date().addingTimeInterval(10)
            while process.isRunning, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
            if process.isRunning {
                process.terminate()
                return nil
            }
            return process.terminationStatus
        }
    }

    private func spawn(socket: URL) throws -> HostProcess {
        let exe = try #require(Self.hostExecutable(), "nexus-native-host not built; run `swift build --product nexus-native-host`")
        let process = Process()
        process.executableURL = exe
        process.arguments = ["chrome-extension://\(ChromeExtensionIdentity.extensionID)/"]
        var env = ProcessInfo.processInfo.environment
        env[IPCClient.socketEnvironmentKey] = socket.path
        env["NEXUS_IPC_NO_LAUNCH"] = "1"
        process.environment = env
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        return HostProcess(process: process, stdin: input.fileHandleForWriting, stdout: output.fileHandleForReading)
    }

    @Test("Framed ping through the host reaches a test IPC server and returns a framed pong")
    func pingPong() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let socket = dir.appendingPathComponent("s.sock")
        let server = IPCServer(configuration: IPCServer.Configuration(socketURL: socket)) { data in
            guard let message = try? BrowserMessageValidator.decode(data) else {
                return BrowserResponseMessage(requestId: nil, response: .error(message: "bad")).encodedOrFallback()
            }
            return BrowserResponseMessage(requestId: message.requestId, response: .pong(appVersion: "e2e")).encodedOrFallback()
        }
        try await server.start()
        let host = try spawn(socket: socket)
        try host.send(BrowserWireRequest(type: "ping", requestId: "e2e-1", browser: "chrome", extensionVersion: "1.0.0"))
        let first = try #require(try host.receive())
        #expect(first.response == .pong(appVersion: "e2e"))
        #expect(first.requestId == "e2e-1")
        // Several messages over one host process.
        try host.send(BrowserWireRequest(type: "ping", requestId: "e2e-2", browser: "chrome"))
        #expect(try host.receive()?.requestId == "e2e-2")
        #expect(await host.finish() == 0)
        await server.stop()
    }

    @Test("Full chain: host -> IPC -> BrowserIntegrationManager -> download handler")
    func fullChain() async throws {
        let dir = try TestPaths.shortTempDirectory()
        let home = try TestPaths.tempDirectory()
        defer { TestPaths.remove(dir); TestPaths.remove(home) }
        let recorder = HandlerRecorder()
        let manager = BrowserIntegrationManager(
            repository: InMemoryBrowserRepository(), settings: SettingsService(repository: InMemorySettingsRepository()),
            paths: AppPaths(root: home), hostExecutableURL: URL(fileURLWithPath: "/tmp/host"), extensionsRootURL: nil,
            appVersion: "1.2.3", homeDirectory: home, socketURL: dir.appendingPathComponent("s.sock"), handlers: recorder.handlers)
        try await manager.start()
        let host = try spawn(socket: manager.socketURL)
        try host.send(.download("https://files.example.com/big.zip", fileSize: 50_000_000, requestId: "dl-1"))
        let response = try #require(try host.receive())
        guard case .accepted(let ids) = response.response else {
            Issue.record("expected accepted, got \(response.response)")
            _ = await host.finish()
            await manager.stop()
            return
        }
        #expect(ids.count == 1)
        #expect(response.requestId == "dl-1")
        #expect(await recorder.downloads.first?.url.absoluteString == "https://files.example.com/big.zip")
        #expect(await host.finish() == 0)
        await manager.stop()
    }

    @Test("When the app is unreachable the host answers rejected/app-unavailable")
    func appUnavailable() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let host = try spawn(socket: dir.appendingPathComponent("missing.sock"))
        try host.send(.download("https://files.example.com/a.zip", requestId: "auto-1"))
        let auto = try #require(try host.receive())
        #expect(auto.response == .rejected(reason: .appUnavailable, message: "Nexus Download Manager is not running"))
        #expect(auto.requestId == "auto-1")
        try host.send(.download("https://files.example.com/a.zip", explicit: true, requestId: "explicit-1"))
        let explicit = try #require(try host.receive())
        guard case .rejected(.appUnavailable, _) = explicit.response else { Issue.record("expected app-unavailable"); return }
        #expect(await host.finish() == 0)
    }

    @Test("The host exits with an error on an oversized frame and never writes garbage")
    func oversizedInput() async throws {
        let dir = try TestPaths.shortTempDirectory()
        defer { TestPaths.remove(dir) }
        let host = try spawn(socket: dir.appendingPathComponent("missing.sock"))
        let length = UInt32(BrowserProtocolLimits.maxMessageBytes + 1).littleEndian
        try FileDescriptorIO.writeAll(host.stdin.fileDescriptor, withUnsafeBytes(of: length) { Data($0) }, deadline: MonotonicClock.now() + 5)
        #expect(try host.receive() == nil) // stdout closed without any bytes
        let status = await host.finish()
        #expect(status == 1)
    }

    @Test("Launch decision: only user-initiated requests may start the app")
    func launchDecision() throws {
        func data(_ r: BrowserWireRequest) throws -> Data { try r.encoded() }
        #expect(NativeHostRelay.shouldLaunchApp(for: try data(BrowserWireRequest(type: "openApp", browser: "chrome"))))
        #expect(NativeHostRelay.shouldLaunchApp(for: try data(BrowserWireRequest(type: "downloadBatch", browser: "chrome"))))
        #expect(NativeHostRelay.shouldLaunchApp(for: try data(.download("https://e.com/a", explicit: true))))
        #expect(!NativeHostRelay.shouldLaunchApp(for: try data(.download("https://e.com/a", explicit: false))))
        #expect(!NativeHostRelay.shouldLaunchApp(for: try data(BrowserWireRequest(type: "ping", browser: "chrome"))))
        #expect(!NativeHostRelay.shouldLaunchApp(for: try data(BrowserWireRequest(type: "getConfig", browser: "chrome"))))
        #expect(!NativeHostRelay.shouldLaunchApp(for: Data("garbage".utf8)))
    }
}
