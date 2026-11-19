import Foundation
import CryptoKit
import NexusCore
import NexusNetworking
import NexusFileSystem
import NexusTestSupport
@testable import NexusDownloadEngine

/// Builds a DownloadManager wired to in-memory repositories, a temp download folder and a
/// loopback HTTP server. Retry delays are shortened so failure paths run quickly.
final class EngineHarness: Sendable {
    let server: LocalHTTPServer
    let root: URL
    let downloads: URL
    let paths: AppPaths
    let repository: InMemoryDownloadRepository
    let queues: InMemoryQueueRepository
    let history = InMemoryHistoryRepository()
    let settings: SettingsService
    let secrets = InMemorySecretStore()

    init(server: LocalHTTPServer, maxConcurrent: Int = 4, configure: @Sendable (inout AppSettings) -> Void = { _ in }) async throws {
        self.server = server
        root = try TestPaths.makeTempDirectory(prefix: "nxe")
        downloads = root.appendingPathComponent("dl", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        paths = AppPaths(root: root.appendingPathComponent("data", isDirectory: true))
        try paths.createDirectories()
        repository = InMemoryDownloadRepository()
        queues = InMemoryQueueRepository(maxConcurrent: 8)
        var s = AppSettings()
        s.general.defaultDownloadDirectory = downloads.path
        s.general.organizeByCategory = false
        s.downloads.maxConcurrentDownloads = maxConcurrent
        s.downloads.retryBaseDelaySeconds = 0.05
        s.downloads.maxRetries = 5
        s.downloads.minimumSegmentSize = 256 << 10
        s.downloads.adaptiveConnections = false
        s.downloads.connectionTimeoutSeconds = 10
        s.resources.progressPersistInterval = 0.5
        configure(&s)
        settings = SettingsService(repository: InMemorySettingsRepository(s), initial: s)
        _ = try await settings.load()
    }

    func makeManager(reachability: NetworkReachabilityMonitor? = nil) -> DownloadManager {
        DownloadManager(dependencies: DownloadEngineDependencies(
            repository: repository, queues: queues, history: history, categories: StaticCategoryRepository(),
            settings: settings, paths: paths, secretStore: secrets, reachability: reachability))
    }

    func cleanup() { TestPaths.remove(root) }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(file: URL) throws -> String {
        sha256(try Data(contentsOf: file))
    }
}

enum WaitError: Error { case timeout(String) }

/// Polls `condition` every 50 ms until it is true or `timeout` elapses.
func waitUntil(_ description: String, timeout: TimeInterval = 30,
               _ condition: @Sendable () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    throw WaitError.timeout(description)
}

func waitForStatus(_ manager: DownloadManager, _ id: UUID, _ statuses: Set<DownloadStatus>,
                   timeout: TimeInterval = 30) async throws -> DownloadItem {
    do {
        try await waitUntil("status in \(statuses)", timeout: timeout) {
            guard let s = await manager.download(id)?.status else { return false }
            return statuses.contains(s)
        }
    } catch {
        let item = await manager.download(id)
        let snap = await manager.snapshot(id)
        let segs = snap?.segments.map { "#\($0.index)[\($0.start)-\($0.end)] \($0.downloaded)\($0.isActive ? "*" : "")" } ?? []
        throw WaitError.timeout("stuck in \(item?.status.rawValue ?? "?") downloaded=\(item?.downloadedBytes ?? -1)/\(item?.totalBytes ?? -1) conns=\(snap?.activeConnections ?? -1) err=\(item?.errorMessage ?? "-") segs=\(segs)")
    }
    guard let item = await manager.download(id) else { throw WaitError.timeout("item vanished") }
    return item
}
