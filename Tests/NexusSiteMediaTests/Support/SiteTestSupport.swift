import Foundation
import NexusCore
import NexusTestSupport
@testable import NexusSiteMedia

/// Test fixtures next to this file (`Tests/NexusSiteMediaTests/Fixtures`).
enum Fixture {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures", isDirectory: true)

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name) }
    static func data(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }
}

/// A private folder holding a copy of the fake yt-dlp script (our own test code) and its control
/// files, plus a toolchain pointing at it.
final class FakeEngine: @unchecked Sendable {
    let root: URL
    let binDirectory: URL
    let executable: URL
    let runtime: URL

    init(version: String = "2026.10.26") throws {
        root = try TestPaths.makeTempDirectory(prefix: "nxsm")
        binDirectory = root.appendingPathComponent("bin", isDirectory: true)
        runtime = root.appendingPathComponent("runtime", isDirectory: true)
        try FileManager.default.createDirectory(at: binDirectory, withIntermediateDirectories: true)
        executable = binDirectory.appendingPathComponent("yt-dlp")
        try FileManager.default.copyItem(at: Fixture.url("fake-yt-dlp.sh"), to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try write("version", version + "\n")
        try write("help.txt", YtDlpArgumentBuilder.requiredHelpFlags.map { "  \($0) VALUE   description" }.joined(separator: "\n") + "\n")
    }

    deinit { TestPaths.remove(root) }

    func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: binDirectory.appendingPathComponent(name))
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: binDirectory.appendingPathComponent(name))
    }

    func copyFixture(_ fixture: String, as name: String) throws {
        let dest = binDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: Fixture.url(fixture), to: dest)
    }

    var toolchain: SiteToolchain {
        SiteToolchain(ytDlp: executable, ytDlpVersion: "2026.10.26", channel: .stable, runtimeDirectory: runtime)
    }

    /// Files written by runs, e.g. `records("argv")`, in run order.
    func records(_ prefix: String) -> [String] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: binDirectory.path)) ?? []).filter { $0.hasPrefix(prefix + ".") }
        let sorted = names.sorted { a, b in
            let da = (try? fm.attributesOfItem(atPath: binDirectory.appendingPathComponent(a).path)[.creationDate] as? Date) ?? .distantPast
            let db = (try? fm.attributesOfItem(atPath: binDirectory.appendingPathComponent(b).path)[.creationDate] as? Date) ?? .distantPast
            return da == db ? a < b : da < db
        }
        return sorted.compactMap { try? String(contentsOf: binDirectory.appendingPathComponent($0), encoding: .utf8) }
    }

    func argvRuns() -> [[String]] {
        records("argv").map { $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).dropLast().map { $0 } }
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: binDirectory.appendingPathComponent(name).path)
    }

    func read(_ name: String) -> String? {
        try? String(contentsOf: binDirectory.appendingPathComponent(name), encoding: .utf8)
    }

    /// Payload files and the `formats` control file for an "ok" run.
    func prepareDownload(_ formats: [(id: String, ext: String, data: Data)]) throws {
        var lines: [String] = []
        for format in formats {
            let src = root.appendingPathComponent("payload-\(format.id).\(format.ext)")
            try format.data.write(to: src)
            lines.append("\(format.id) \(format.ext) \(src.path)")
        }
        try write("formats", lines.joined(separator: "\n") + "\n")
    }

    func prepareDownload(files: [(id: String, ext: String, source: URL)]) throws {
        try write("formats", files.map { "\($0.id) \($0.ext) \($0.source.path)" }.joined(separator: "\n") + "\n")
    }
}

struct FixedToolchain: SiteToolchainProviding {
    let value: SiteToolchain
    func toolchain() async throws -> SiteToolchain { value }
}

final class FakeUpdater: SiteEngineUpdating, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    let result: Bool
    let onRefresh: @Sendable () -> Void

    init(result: Bool, onRefresh: @escaping @Sendable () -> Void = {}) {
        self.result = result
        self.onRefresh = onRefresh
    }

    var callCount: Int { lock.withLock { calls } }

    func refreshEngineAfterSiteChange() async -> Bool {
        lock.withLock { calls += 1 }
        onRefresh()
        return result
    }
}

/// Collects progress callbacks.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(Int64, Int64?)] = []

    func record(_ done: Int64, _ total: Int64?) { lock.withLock { values.append((done, total)) } }
    var all: [(Int64, Int64?)] { lock.withLock { values } }
}

/// Polls until `condition` holds (or the timeout passes).
func eventually(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return condition()
}

func processIsAlive(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

/// Builds ZIP archives (stored entries) for installer tests, including hostile ones.
struct ZipBuilder {
    enum Kind { case file(Data, mode: UInt16), directory, symlink(String) }
    private var entries: [(String, Kind)] = []

    mutating func file(_ name: String, _ data: Data, mode: UInt16 = 0o644) { entries.append((name, .file(data, mode: mode))) }
    mutating func directory(_ name: String) { entries.append((name, .directory)) }
    mutating func symlink(_ name: String, target: String) { entries.append((name, .symlink(target))) }

    func build() -> Data {
        var out = Data()
        var central = Data()
        func le16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        for (name, kind) in entries {
            let nameData = Data(name.utf8)
            let (payload, mode): (Data, UInt32) = {
                switch kind {
                case .file(let d, let m): return (d, 0o100000 | UInt32(m))
                case .directory: return (Data(), 0o040755)
                case .symlink(let t): return (Data(t.utf8), 0o120777)
                }
            }()
            let crc = Self.crc32(payload)
            let offset = UInt32(out.count)
            out += le32(0x0403_4B50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
            out += le32(crc) + le32(UInt32(payload.count)) + le32(UInt32(payload.count))
            out += le16(UInt16(nameData.count)) + le16(0) + nameData + payload
            central += le32(0x0201_4B50) + le16(0x031E) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
            central += le32(crc) + le32(UInt32(payload.count)) + le32(UInt32(payload.count))
            central += le16(UInt16(nameData.count)) + le16(0) + le16(0) + le16(0) + le16(0)
            central += le32(mode << 16) + le32(offset) + nameData
        }
        let cdOffset = UInt32(out.count)
        out += central
        out += le32(0x0605_4B50) + le16(0) + le16(0) + le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        out += le32(UInt32(central.count)) + le32(cdOffset) + le16(0)
        return out
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return crc ^ 0xFFFF_FFFF
    }
}
