// nexus-bench — reproducible local benchmarks.
//
//   swift run -c release nexus-bench [--size MiB] [--connections 1,4,8,16] [--throttle KiB/s]
//   swift run -c release nexus-bench --mode db [--rows 10000]
//
// HTTP mode serves an in-memory resource from a loopback server and downloads it with the real
// engine (in-memory repositories, temp directory), verifying SHA-256 for every run. With
// --throttle each server connection is limited, which shows the effect of multi-connection
// acceleration against per-connection-limited servers.
import Foundation
import CryptoKit
import NexusCore
import NexusNetworking
import NexusFileSystem
import NexusDownloadEngine
import NexusPersistence
import NexusTestSupport

struct Options {
    var mode = "http"
    var sizeMiB = 256
    var connections = [1, 4, 8, 16]
    var throttleKiB: Int?
    var rows = 10_000

    init(_ args: [String]) {
        var it = args.dropFirst().makeIterator()
        while let a = it.next() {
            switch a {
            case "--mode": mode = it.next() ?? mode
            case "--size": sizeMiB = Int(it.next() ?? "") ?? sizeMiB
            case "--connections": connections = (it.next() ?? "").split(separator: ",").compactMap { Int($0) }
            case "--throttle": throttleKiB = Int(it.next() ?? "")
            case "--rows": rows = Int(it.next() ?? "") ?? rows
            default: break
            }
        }
    }
}

let options = Options(CommandLine.arguments)

func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

func runHTTP() async throws {
    let server = LocalHTTPServer()
    try await server.start()
    defer { server.stop() }
    let data = DeterministicData.bytes(count: options.sizeMiB << 20, seed: 42)
    let expected = hex(data)
    server.register(path: "/bench.bin", data: data,
                    options: .init(etag: "\"bench\"", bytesPerSecond: options.throttleKiB.map { $0 << 10 }))
    print("# nexus-bench HTTP — \(options.sizeMiB) MiB over loopback" + (options.throttleKiB.map { ", server limit \($0) KiB/s per connection" } ?? ""))
    print("")
    print("| connections | seconds | MB/s | peak RSS | CPU % | SHA-256 |")
    print("|---:|---:|---:|---:|---:|:---|")
    for c in options.connections {
        let root = try TestPaths.makeTempDirectory(prefix: "nxb")
        defer { TestPaths.remove(root) }
        let paths = AppPaths(root: root.appendingPathComponent("data"))
        try paths.createDirectories()
        let dl = root.appendingPathComponent("dl")
        try FileManager.default.createDirectory(at: dl, withIntermediateDirectories: true)
        var s = AppSettings()
        s.general.defaultDownloadDirectory = dl.path
        s.general.organizeByCategory = false
        s.downloads.adaptiveConnections = false
        s.downloads.computeSHA256OnCompletion = false
        s.downloads.detectDuplicates = false
        let settings = SettingsService(repository: InMemorySettingsRepository(s), initial: s)
        _ = try await settings.load()
        let db = try DatabaseManager.inMemory()
        let manager = DownloadManager(dependencies: DownloadEngineDependencies(
            repository: GRDBDownloadRepository(database: db), queues: GRDBQueueRepository(database: db),
            history: GRDBHistoryRepository(database: db), categories: GRDBCategoryRepository(database: db),
            settings: settings, paths: paths, secretStore: InMemorySecretStore()))
        try await manager.start()
        var monitor = ProcessResourceMonitor.sample(previous: nil).1
        var peak: Int64 = 0
        var cpuSamples: [Double] = []
        let started = MonotonicClock.now()
        let item = try await manager.add(NewDownloadRequest(url: server.url(for: "/bench.bin"), maxConnections: c))
        while let cur = await manager.download(item.id), cur.status != .completed, cur.status != .failed {
            try await Task.sleep(nanoseconds: 100_000_000)
            let (sample, next) = ProcessResourceMonitor.sample(previous: monitor)
            monitor = next
            peak = max(peak, sample.residentBytes)
            cpuSamples.append(sample.cpuPercent)
        }
        let elapsed = MonotonicClock.now() - started
        guard let done = await manager.download(item.id), done.status == .completed else {
            print("| \(c) | failed: \(await manager.download(item.id)?.errorMessage ?? "?") | | | | |")
            continue
        }
        let ok = hex(try Data(contentsOf: done.destinationURL)) == expected
        let mbps = Double(data.count) / 1_000_000 / elapsed
        let cpu = cpuSamples.isEmpty ? 0 : cpuSamples.reduce(0, +) / Double(cpuSamples.count)
        print(String(format: "| %d | %.2f | %.1f | %@ | %.0f | %@ |", c, elapsed, mbps,
                     Formatting.bytes(peak), cpu, ok ? "match" : "MISMATCH"))
        await manager.shutdown()
    }
}

func runDB() async throws {
    let (insert, progress) = try await PersistenceBenchmark.run(rows: options.rows)
    print("# nexus-bench database — \(options.rows) rows")
    print("")
    print("| operation | seconds | rows/s |")
    print("|---|---:|---:|")
    print(String(format: "| insert downloads | %.3f | %.0f |", insert, Double(options.rows) / max(insert, 1e-9)))
    print(String(format: "| batched progress updates | %.3f | %.0f |", progress, Double(options.rows) / max(progress, 1e-9)))
}

do {
    if options.mode == "db" { try await runDB() } else { try await runHTTP() }
} catch {
    FileHandle.standardError.write(Data("nexus-bench failed: \(error.localizedDescription)\n".utf8))
    exit(1)
}
