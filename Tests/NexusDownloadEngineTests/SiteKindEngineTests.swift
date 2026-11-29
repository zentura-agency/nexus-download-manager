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
    private var runs: [(id: UUID, speedLimit: Int64?)] = []
    let hang: Bool

    init(hang: Bool = false) { self.hang = hang }

    var cookies: [String?] { lock.withLock { cookieValues } }
    var plainCalls: Int { lock.withLock { plain } }
    var workDirectories: [URL] { lock.withLock { dirs } }
    /// Every start of the site engine: which download, and the --limit-rate it was given.
    var starts: [(id: UUID, speedLimit: Int64?)] { lock.withLock { runs } }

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
            runs.append((item.id, item.speedLimit))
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
    func start(_ handler: RecordingSiteHandler, configure: @escaping @Sendable (inout AppSettings) -> Void = { _ in })
        async throws -> (LocalHTTPServer, EngineHarness, DownloadManager) {
        let server = LocalHTTPServer()
        try await server.start()
        let h = try await EngineHarness(server: server, configure: configure)
        let m = DownloadManager(dependencies: DownloadEngineDependencies(
            repository: h.repository, queues: h.queues, history: h.history, categories: StaticCategoryRepository(),
            settings: h.settings, paths: h.paths, secretStore: h.secrets, mediaHandlers: [handler]))
        try await m.start()
        return (server, h, m)
    }

    func request(cookies: String? = "SID=abc", allowDuplicate: Bool = false) -> NewDownloadRequest {
        NewDownloadRequest(url: URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!, kind: .site, source: .media,
                           fileName: "Video.mp4", cookies: cookies, allowDuplicate: allowDuplicate,
                           mediaVariantJSON: #"{"kind":"sitePage"}"#)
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
    @Test("Site videos: each gets an equal share of the global limit; a running one restarts with the smaller share")
    func globalLimitIsShared() async throws {
        let handler = RecordingSiteHandler(hang: true)
        let (server, h, m) = try await start(handler) { $0.downloads.globalSpeedLimit = 1_000_000 }
        defer { server.stop(); h.cleanup() }
        let first = try await m.add(request(cookies: nil, allowDuplicate: true))
        try await waitUntil("first started") { handler.starts.count == 1 }
        #expect(handler.starts[0].id == first.id && handler.starts[0].speedLimit == 1_000_000, "alone: the whole limit")
        let second = try await m.add(request(cookies: nil, allowDuplicate: true))
        // The second starts with half; the first is restarted with half (it continues from its files).
        try await waitUntil("first restarted with its share") {
            handler.starts.contains { $0.id == first.id && $0.speedLimit == 500_000 }
                && handler.starts.contains { $0.id == second.id && $0.speedLimit == 500_000 }
        }
        _ = try await waitForStatus(m, first.id, [.downloading])
        _ = try await waitForStatus(m, second.id, [.downloading])
        let firstRuns = handler.starts.filter { $0.id == first.id }.count
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(handler.starts.filter { $0.id == first.id }.count == firstRuns, "no restart loop")
        try await m.cancel(first.id)
        try await m.cancel(second.id)
    }

    @Test("Site videos: a new per-download limit or a schedule's bandwidth limit restarts the running video with it")
    func limitChangesApplyToRunningSiteVideos() async throws {
        let handler = RecordingSiteHandler(hang: true)
        let (server, h, m) = try await start(handler)
        defer { server.stop(); h.cleanup() }
        let item = try await m.add(request(cookies: nil, allowDuplicate: true))
        try await waitUntil("started") { handler.starts.count == 1 }
        #expect(handler.starts[0].speedLimit == nil, "no limit set: unlimited")
        try await m.setSpeedLimit(item.id, bytesPerSecond: 200_000)
        try await waitUntil("restarted with 200 KB/s") { handler.starts.last?.speedLimit == 200_000 }
        await m.setGlobalSpeedLimitOverride(100_000)
        try await waitUntil("restarted with the schedule's limit") { handler.starts.last?.speedLimit == 100_000 }
        await m.setGlobalSpeedLimitOverride(nil)
        try await waitUntil("back to its own limit") { handler.starts.last?.speedLimit == 200_000 }
        let partial = try #require(handler.workDirectories.last).appendingPathComponent("tmp/nexus.137.mp4.part")
        #expect(FileManager.default.fileExists(atPath: partial.path), "restarts keep the partial files")
        try await m.cancel(item.id)
    }

    @Test("At most maxConcurrentSiteJobs site videos run at once; other downloads still start")
    func siteJobCap() async throws {
        let handler = RecordingSiteHandler(hang: true)
        let (server, h, m) = try await start(handler) { $0.siteVideo.maxConcurrentSiteJobs = 1 }
        defer { server.stop(); h.cleanup() }
        let first = try await m.add(request(cookies: nil, allowDuplicate: true))
        let second = try await m.add(request(cookies: nil, allowDuplicate: true))
        try await waitUntil("one started") { handler.starts.count >= 1 }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(Set(handler.starts.map(\.id)).count == 1)
        #expect(await m.download(second.id)?.status == .queued)
        try await m.cancel(first.id)
        try await waitUntil("the second starts when the first stops") { handler.starts.contains { $0.id == second.id } }
        try await m.cancel(second.id)
    }
}
