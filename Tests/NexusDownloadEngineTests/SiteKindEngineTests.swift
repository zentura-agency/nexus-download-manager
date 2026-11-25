import Foundation
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusDownloadEngine

/// Test double for the site handler: records what the engine hands it.
final class RecordingSiteHandler: SiteMediaDownloadHandling, @unchecked Sendable {
    private let lock = NSLock()
    private var cookieValues: [String?] = []
    private var plain = 0
    private var dirs: [URL] = []
    let hang: Bool

    init(hang: Bool = false) { self.hang = hang }

    var cookies: [String?] { lock.withLock { cookieValues } }
    var plainCalls: Int { lock.withLock { plain } }
    var workDirectories: [URL] { lock.withLock { dirs } }

    func canHandle(_ kind: DownloadKind) -> Bool { kind == .site }

    func download(item: DownloadItem, headers: [HTTPHeader], workingDirectory: URL, outputURL: URL,
                  progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        lock.withLock { plain += 1 }
        throw NexusError.unsupported("the engine must call the cookie-aware variant")
    }

    func download(item: DownloadItem, headers: [HTTPHeader], cookies: String?, workingDirectory: URL, outputURL: URL,
                  progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        lock.withLock {
            cookieValues.append(cookies)
            dirs.append(workingDirectory)
        }
        let part = workingDirectory.appendingPathComponent("tmp/nexus.137.mp4.part")
        try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: part)
        if hang {
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 20_000_000) }
            throw CancellationError()
        }
        try Data("site-video-bytes".utf8).write(to: outputURL)
        progress(16, 16)
    }
}

@Suite("Site downloads in the engine", .serialized)
struct SiteKindEngineTests {
    func start(_ handler: RecordingSiteHandler) async throws -> (LocalHTTPServer, EngineHarness, DownloadManager) {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server)
        let m = DownloadManager(dependencies: DownloadEngineDependencies(
            repository: h.repository, queues: h.queues, history: h.history, categories: StaticCategoryRepository(),
            settings: h.settings, paths: h.paths, secretStore: h.secrets, mediaHandlers: [handler]))
        try await m.start()
        return (server, h, m)
    }

    func request(cookies: String? = "SID=abc") -> NewDownloadRequest {
        NewDownloadRequest(url: URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!, kind: .site, source: .media,
                           fileName: "Video.mp4", cookies: cookies, mediaVariantJSON: #"{"kind":"sitePage"}"#)
    }

    @Test(".site items run through the media path, get their Keychain cookies, and complete")
    func completes() async throws {
        let handler = RecordingSiteHandler()
        let (server, h, m) = try await start(handler)
        defer { server.stop(); h.cleanup() }
        let item = try await m.add(request())
        #expect(item.kind == .site && item.hasCookies)
        let done = try await waitForStatus(m, item.id, [.completed, .failed])
        #expect(done.status == .completed, "\(done.errorMessage ?? "")")
        #expect(try String(contentsOf: done.destinationURL, encoding: .utf8) == "site-video-bytes")
        #expect(handler.cookies == ["SID=abc"])
        #expect(handler.plainCalls == 0)
        // The work folder is removed after completion.
        let work = try #require(handler.workDirectories.first)
        #expect(!FileManager.default.fileExists(atPath: work.path))
    }

    @Test("Pause keeps the work folder (partial files); cancel removes it")
    func pauseAndCancel() async throws {
        let handler = RecordingSiteHandler(hang: true)
        let (server, h, m) = try await start(handler)
        defer { server.stop(); h.cleanup() }
        let item = try await m.add(request(cookies: nil))
        try await waitUntil("handler started") { !handler.workDirectories.isEmpty }
        let work = try #require(handler.workDirectories.first)
        try await waitUntil("partial written") {
            FileManager.default.fileExists(atPath: work.appendingPathComponent("tmp/nexus.137.mp4.part").path)
        }
        try await m.pause(item.id)
        _ = try await waitForStatus(m, item.id, [.paused])
        #expect(FileManager.default.fileExists(atPath: work.appendingPathComponent("tmp/nexus.137.mp4.part").path))
        #expect(handler.cookies == [nil])
        try await m.cancel(item.id)
        _ = try await waitForStatus(m, item.id, [.cancelled])
        #expect(!FileManager.default.fileExists(atPath: work.path))
    }
}
