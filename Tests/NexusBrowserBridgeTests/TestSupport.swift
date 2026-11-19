import Foundation
import NexusCore
@testable import NexusBrowserBridge

/// In-memory ``BrowserIntegrationRepository`` fake.
actor InMemoryBrowserRepository: BrowserIntegrationRepository {
    private(set) var stored: [BrowserKind: BrowserIntegrationState] = [:]
    private(set) var saveCount = 0

    init(_ states: [BrowserIntegrationState] = []) {
        for s in states { stored[s.browser] = s }
    }

    func fetchAll() async throws -> [BrowserIntegrationState] { Array(stored.values) }

    func save(_ state: BrowserIntegrationState) async throws {
        stored[state.browser] = state
        saveCount += 1
    }
}

/// Records handler invocations and returns scripted results.
actor HandlerRecorder {
    private(set) var downloads: [BrowserDownloadRequest] = []
    private(set) var batches: [[BrowserDownloadRequest]] = []
    private(set) var openAppCount = 0
    var downloadResult: Result<UUID, NexusError> = .success(UUID())

    func recordDownload(_ r: BrowserDownloadRequest) -> Result<UUID, NexusError> {
        downloads.append(r)
        return downloadResult
    }

    func recordBatch(_ r: [BrowserDownloadRequest]) -> Result<[UUID], NexusError> {
        batches.append(r)
        return .success(r.map { _ in UUID() })
    }

    func recordOpenApp() { openAppCount += 1 }

    func setDownloadResult(_ r: Result<UUID, NexusError>) { downloadResult = r }

    nonisolated var handlers: BrowserIntegrationHandlers {
        BrowserIntegrationHandlers(
            onDownload: { await self.recordDownload($0) },
            onBatch: { await self.recordBatch($0) },
            onOpenApp: { await self.recordOpenApp() }
        )
    }
}

enum TestPaths {
    /// Short directory under /tmp (Unix socket paths must stay under 104 bytes).
    static func shortTempDirectory() throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/nx-\(UUID().uuidString.prefix(8).lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Regular temporary directory (manifests, app paths).
    static func tempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-bridge-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Package root derived from this source file's location.
    static var packageRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
}

/// Polls `condition` until true or `timeout` elapses.
func eventually(timeout: TimeInterval = 5, _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
}

extension BrowserWireRequest {
    static func download(_ url: String, explicit: Bool = false, browser: String = "chrome", fileSize: Int64? = nil,
                         filename: String? = nil, cookies: String? = nil, requestId: String = "req-1") -> BrowserWireRequest {
        BrowserWireRequest(type: "download", requestId: requestId, browser: browser, extensionVersion: "1.0.0", url: url,
                           referrer: "https://pages.example.com/", pageURL: "https://pages.example.com/",
                           filename: filename, fileSize: fileSize, headers: ["User-Agent": "TestUA"], cookies: cookies,
                           incognito: false, explicit: explicit)
    }
}
