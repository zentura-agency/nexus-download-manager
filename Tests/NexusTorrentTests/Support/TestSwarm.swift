import CryptoKit
import Foundation
import NexusCore
import NexusTorrent

/// One torrent client in a local loopback swarm (own session, repository, data root).
struct TestNode: Sendable {
    let manager: TorrentManager
    let repository: InMemoryTorrentRepository
    let history: InMemoryHistoryRepository
    let paths: AppPaths
    let downloads: URL
    let root: URL

    func port() async -> Int {
        await manager.sessionStats().listenPort ?? 0
    }

    func item(_ id: UUID) async -> TorrentItem? {
        await manager.torrent(id)
    }
}

enum TestEnv {
    /// Short temp root under /tmp (keeps any socket paths well below 104 bytes).
    static func makeTempDir() throws -> URL {
        let url = URL(fileURLWithPath: "/tmp/nxt-\(UUID().uuidString.prefix(8).lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func defaultSettings() -> TorrentSettings {
        var t = TorrentSettings()
        t.seedIndefinitely = true
        t.globalUploadLimit = 0
        t.globalDownloadLimit = 0
        t.enableUPnP = false
        t.enableNATPMP = false
        return t
    }

    /// Creates and starts a node. Pass `repository`/`root` to simulate an app restart.
    static func makeNode(torrentSettings: TorrentSettings = defaultSettings(),
                         overrides: TorrentSessionOverrides = .loopback(),
                         repository: InMemoryTorrentRepository? = nil,
                         history: InMemoryHistoryRepository? = nil,
                         root: URL? = nil) async throws -> TestNode {
        let root = try root ?? makeTempDir()
        let downloads = root.appendingPathComponent("dl", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        var app = AppSettings()
        app.torrents = torrentSettings
        app.torrents.defaultSavePath = downloads.path
        app.general.defaultDownloadDirectory = downloads.path
        let settings = SettingsService(repository: InMemorySettingsRepository(app), initial: app)
        let paths = AppPaths(root: root.appendingPathComponent("data", isDirectory: true))
        let repo = repository ?? InMemoryTorrentRepository()
        let hist = history ?? InMemoryHistoryRepository()
        let manager = TorrentManager(repository: repo, settings: settings, paths: paths, history: hist,
                                     overrides: overrides)
        try await manager.start()
        return TestNode(manager: manager, repository: repo, history: hist, paths: paths, downloads: downloads, root: root)
    }

    /// Writes `size` random bytes to `url` (creating parent directories).
    static func writeRandomFile(_ url: URL, size: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(count: size)
        data.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { arc4random_buf(base, raw.count) }
        }
        try data.write(to: url)
    }

    static func sha256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Polls `condition` every 100 ms until it holds or `timeout` elapses.
    static func waitUntil(timeout: TimeInterval, _ condition: @Sendable () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await condition()
    }

    /// Creates a seeder node holding `files` (relative paths under one directory, or a single
    /// file when `files.count == 1` and `singleFile` is true) and waits until it seeds.
    static func makeSeeder(files: [(path: String, size: Int)], singleFile: Bool,
                           options: TorrentCreator.Options = .init(),
                           settings: TorrentSettings = defaultSettings()) async throws -> Seeder {
        let node = try await makeNode(torrentSettings: settings)
        let content: URL
        if singleFile, let only = files.first {
            content = node.downloads.appendingPathComponent(only.path)
            try writeRandomFile(content, size: only.size)
        } else {
            content = node.downloads.appendingPathComponent("payload", isDirectory: true)
            for f in files { try writeRandomFile(content.appendingPathComponent(f.path), size: f.size) }
        }
        let torrent = try await TorrentCreator.create(source: content, options: options)
        let item = try await node.manager.add(AddTorrentRequest(source: .torrentFile(torrent), savePath: node.downloads.path))
        let seeding = await waitUntil(timeout: 30) { await node.item(item.id)?.state == .seeding }
        guard seeding else { throw NexusError.torrent("seeder did not reach seeding state") }
        return Seeder(node: node, torrent: torrent, item: item, content: content)
    }

    static func cleanup(_ nodes: [TestNode]) async {
        for n in nodes {
            await n.manager.shutdown()
            remove(n.root)
        }
    }
}

struct Seeder: Sendable {
    let node: TestNode
    let torrent: Data
    let item: TorrentItem
    /// File or directory holding the payload.
    let content: URL
}

/// Collects the first event matching a predicate.
final class EventProbe: Sendable {
    private let task: Task<TorrentEvent?, Never>

    init(_ stream: AsyncStream<TorrentEvent>, where predicate: @escaping @Sendable (TorrentEvent) -> Bool) {
        task = Task {
            for await e in stream where predicate(e) { return e }
            return nil
        }
    }

    /// Waits up to `timeout` seconds for the event.
    func value(timeout: TimeInterval) async -> TorrentEvent? {
        let t = task
        return await withTaskGroup(of: TorrentEvent?.self) { group in
            group.addTask { await t.value }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            t.cancel()
            return first
        }
    }
}
