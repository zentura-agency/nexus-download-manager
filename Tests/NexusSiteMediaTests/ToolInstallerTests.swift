import CryptoKit
import Darwin
import Foundation
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusSiteMedia

/// A fake GitHub (and ffmpeg host) on a loopback server, plus a private data root.
final class FakeToolHost: @unchecked Sendable {
    let server = LocalHTTPServer()
    let root: URL
    let paths: AppPaths
    private let lock = NSLock()
    private var signatureCalls: [(String, String?)] = []
    var teamID = "TEAMONE111"

    init() async throws {
        try await server.start()
        root = try TestPaths.makeTempDirectory(prefix: "nxti")
        paths = AppPaths(root: root.appendingPathComponent("data", isDirectory: true))
    }

    deinit {
        server.stop()
        TestPaths.remove(root)
    }

    var policy: ToolSourcePolicy {
        ToolSourcePolicy(apiBaseURL: server.baseURL, ffmpegBaseURL: server.baseURL, allowedHosts: ["127.0.0.1"],
                         requireHTTPS: false)
    }

    var signatureChecks: [(String, String?)] { lock.withLock { signatureCalls } }

    func installer(settings: SiteVideoSettings = SiteVideoSettings()) -> ToolInstaller {
        let hooks = ToolInstallerHooks(
            architectureCheck: { _ in },
            ytDlpSmokeTest: { exe, tag, toolchain in try await ToolInstaller.standardSmokeTest(exe, tag: tag, toolchain: toolchain) },
            codeSignatureCheck: { [self] url, requirement in
                lock.withLock { signatureCalls.append((url.lastPathComponent, requirement)) }
                return lock.withLock { teamID }
            })
        return ToolInstaller(paths: paths, policy: policy, hooks: hooks, settings: { settings })
    }

    static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// A onedir-like yt-dlp archive whose executable is the fake script (test code).
    static func ytDlpZip(version: String, helpFlags: [String] = YtDlpArgumentBuilder.requiredHelpFlags,
                         extra: (inout ZipBuilder) -> Void = { _ in }) throws -> Data {
        var zip = ZipBuilder()
        zip.file("yt-dlp_macos", try Fixture.data("fake-yt-dlp.sh"), mode: 0o755)
        zip.file("version", Data((version + "\n").utf8))
        zip.file("help.txt", Data(helpFlags.map { "  \($0) VALUE  text" }.joined(separator: "\n").utf8))
        zip.directory("_internal/")
        zip.file("_internal/Python.txt", Data("runtime".utf8))
        zip.symlink("_internal/link-inside", target: "Python.txt")
        extra(&zip)
        return zip.build()
    }

    /// Publishes a yt-dlp release (stable or nightly repo).
    func publishYtDlp(tag: String, zip: Data, immutable: Bool = true, apiDigest: String? = nil, sumsDigest: String? = nil,
                      nightly: Bool = false, assetURL: String? = nil) {
        let repo = nightly ? "yt-dlp/yt-dlp-nightly-builds" : "yt-dlp/yt-dlp"
        let base = "/dl/\(repo)/\(tag)"
        server.register(path: "\(base)/yt-dlp_macos.zip", data: zip)
        let sums = "\(sumsDigest ?? Self.sha(zip))  yt-dlp_macos.zip\n0000000000000000000000000000000000000000000000000000000000000000  yt-dlp_macos\n"
        server.register(path: "\(base)/SHA2-256SUMS", data: Data(sums.utf8))
        let release: [String: Any] = [
            "tag_name": tag, "immutable": immutable, "draft": false,
            "assets": [
                ["name": "yt-dlp_macos.zip", "browser_download_url": assetURL ?? server.url(for: "\(base)/yt-dlp_macos.zip").absoluteString,
                 "digest": "sha256:\(apiDigest ?? Self.sha(zip))", "size": zip.count],
                ["name": "SHA2-256SUMS", "browser_download_url": server.url(for: "\(base)/SHA2-256SUMS").absoluteString],
            ],
        ]
        server.register(path: "/repos/\(repo)/releases/latest", data: try! JSONSerialization.data(withJSONObject: release))
    }

    func publishDeno(tag: String, zip: Data, sha256sum: String? = nil) {
        let base = "/dl/deno/\(tag)"
        server.register(path: "\(base)/deno.zip", data: zip)
        server.register(path: "\(base)/deno.zip.sha256sum", data: Data("\(sha256sum ?? Self.sha(zip))  deno-aarch64-apple-darwin.zip\n".utf8))
        let release: [String: Any] = [
            "tag_name": tag, "immutable": true,
            "assets": [
                ["name": "deno-aarch64-apple-darwin.zip", "browser_download_url": server.url(for: "\(base)/deno.zip").absoluteString,
                 "digest": "sha256:\(Self.sha(zip))"],
                ["name": "deno-aarch64-apple-darwin.zip.sha256sum",
                 "browser_download_url": server.url(for: "\(base)/deno.zip.sha256sum").absoluteString],
            ],
        ]
        server.register(path: "/repos/denoland/deno/releases/latest", data: try! JSONSerialization.data(withJSONObject: release))
    }

    func publishFFmpeg(ffmpeg: Data, ffprobe: Data) {
        let base = "/redirect/latest/macos/arm64/release"
        server.register(path: "\(base)/ffmpeg.zip", data: ffmpeg)
        server.register(path: "\(base)/ffmpeg.zip.sha256", data: Data(Self.sha(ffmpeg).utf8))
        server.register(path: "\(base)/ffprobe.zip", data: ffprobe)
        server.register(path: "\(base)/ffprobe.zip.sha256", data: Data("\(Self.sha(ffprobe))  ffprobe.zip".utf8))
    }

    var ytDlpDir: URL { paths.toolsDirectory.appendingPathComponent("yt-dlp") }

    func versionDirectories(_ tool: String) -> [String] {
        let dir = paths.toolsDirectory.appendingPathComponent(tool)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0 != "current" && !$0.hasPrefix(".") }.sorted()
    }

    func currentLink(_ tool: String) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: paths.toolsDirectory.appendingPathComponent("\(tool)/current").path)
    }
}

@Suite("ToolInstaller", .serialized)
struct ToolInstallerTests {
    @Test("Installs a verified yt-dlp: state.json, atomic current link, private folders, toolchain ready")
    func installs() async throws {
        let host = try await FakeToolHost()
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26"))
        let installer = host.installer()
        #expect(try await installer.installYtDlp(channel: .stable) == .installed(version: "2026.10.26"))
        #expect(host.currentLink("yt-dlp") == "2026.10.26")
        #expect(host.versionDirectories("yt-dlp") == ["2026.10.26"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: host.ytDlpDir.path).filter { $0.hasPrefix(".") }
        #expect(leftovers.isEmpty)
        for dir in [host.paths.toolsDirectory, host.ytDlpDir] {
            let mode = (try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue
            #expect(mode == 0o700)
        }
        let state = try String(contentsOf: host.paths.toolsDirectory.appendingPathComponent("state.json"), encoding: .utf8)
        #expect(state.contains("\"version\" : \"2026.10.26\""))
        #expect(state.contains("\"hasImpersonation\" : true"))
        let toolchain = try await installer.toolchain()
        #expect(toolchain.ytDlp.path.hasSuffix("/Tools/yt-dlp/2026.10.26/yt-dlp_macos"))
        #expect(toolchain.ytDlpVersion == "2026.10.26")
        #expect(toolchain.channel == .stable)
        #expect(toolchain.jsRuntime == nil)
        #expect(toolchain.ffmpegDirectory == nil)
        let status = await installer.toolsStatus()
        #expect(status.isReady)
        #expect(!status.hasFFmpeg)
        #expect(status[.ytDlp].version == "2026.10.26")
        // The internal symlink survived extraction and stays inside.
        let link = toolchain.ytDlp.deletingLastPathComponent().appendingPathComponent("_internal/link-inside")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "Python.txt")
        // Same release again: nothing is downloaded twice.
        #expect(try await installer.installYtDlp(channel: .stable) == .alreadyCurrent(version: "2026.10.26"))
    }

    @Test("Two installs at once (the pop-up's and Settings') run one after the other; both succeed")
    func concurrentInstallsAreSerialized() async throws {
        let host = try await FakeToolHost()
        let zip = try FakeToolHost.ytDlpZip(version: "2026.10.26")
        host.publishYtDlp(tag: "2026.10.26", zip: zip)
        // A slow download (about half a second), so the two installs would overlap.
        host.server.register(path: "/dl/yt-dlp/yt-dlp/2026.10.26/yt-dlp_macos.zip", data: zip,
                             options: .init(bytesPerSecond: max(4096, zip.count * 2)))
        let installer = host.installer()
        async let first: Void = installer.install([.ytDlp])
        async let second: Void = installer.install([.ytDlp])
        _ = try await (first, second)
        #expect(host.currentLink("yt-dlp") == "2026.10.26")
        #expect(host.versionDirectories("yt-dlp") == ["2026.10.26"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: host.ytDlpDir.path).filter { $0.hasPrefix(".") }
        #expect(leftovers.isEmpty, "no staging folder left behind")
    }

    @Test("Status: an install that stopped after yt-dlp isn't complete; tools the settings don't manage aren't required")
    func completeness() async throws {
        let host = try await FakeToolHost()
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26"))
        let installer = host.installer()
        _ = try await installer.installYtDlp(channel: .stable)
        let status = await installer.toolsStatus()
        #expect(status.isReady)
        #expect(!status.isComplete)
        #expect(status.missing == [.deno, .ffmpeg])
        var prefs = SiteVideoSettings()
        prefs.jsRuntime = .none
        prefs.ffmpegSource = .none
        let reduced = await host.installer(settings: prefs).toolsStatus()
        #expect(reduced.isComplete, "with Deno and ffmpeg turned off, yt-dlp alone is complete")
        #expect(reduced.missing.isEmpty)
    }

    @Test("Refuses a release that is not immutable")
    func notImmutable() async throws {
        let host = try await FakeToolHost()
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26"), immutable: false)
        await #expect(throws: NexusError.self) { try await host.installer().installYtDlp(channel: .stable) }
        #expect(host.currentLink("yt-dlp") == nil)
        #expect(await host.installer().toolsStatus().isReady == false)
    }

    @Test("Refuses when the API digest, the SUMS line or the computed hash disagree")
    func hashMismatches() async throws {
        let host = try await FakeToolHost()
        let zip = try FakeToolHost.ytDlpZip(version: "2026.10.26")
        let wrong = String(repeating: "ab", count: 32)
        host.publishYtDlp(tag: "2026.10.26", zip: zip, apiDigest: wrong)
        await #expect(throws: NexusError.self) { try await host.installer().installYtDlp(channel: .stable) }
        host.publishYtDlp(tag: "2026.10.26", zip: zip, sumsDigest: wrong)
        await #expect(throws: NexusError.self) { try await host.installer().installYtDlp(channel: .stable) }
        // Both checksums agree with each other but not with the bytes served.
        host.publishYtDlp(tag: "2026.10.26", zip: zip, apiDigest: wrong, sumsDigest: wrong)
        await #expect(throws: NexusError.self) { try await host.installer().installYtDlp(channel: .stable) }
        #expect(host.versionDirectories("yt-dlp").isEmpty)
        #expect(host.currentLink("yt-dlp") == nil)
    }

    @Test("Refuses zip-slip entries, links escaping the folder, and entries written through a link")
    func hostileArchives() async throws {
        let host = try await FakeToolHost()
        let escapeMarker = host.root.appendingPathComponent("escaped.txt")
        let hostile: [(inout ZipBuilder) -> Void] = [
            { $0.file("../escaped.txt", Data("x".utf8)) },
            { $0.file("/tmp/absolute.txt", Data("x".utf8)) },
            { $0.file("a\\..\\b.txt", Data("x".utf8)) },
            { $0.symlink("_internal/out", target: "../../../../escaped-dir") },
            { $0.symlink("abs", target: "/etc") },
            { zip in
                zip.symlink("inner", target: "_internal")
                zip.file("inner/payload.txt", Data("x".utf8))
            },
        ]
        for build in hostile {
            host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26", extra: build))
            await #expect(throws: NexusError.self) { try await host.installer().installYtDlp(channel: .stable) }
        }
        #expect(!FileManager.default.fileExists(atPath: escapeMarker.path))
        #expect(host.versionDirectories("yt-dlp").isEmpty)
        let staging = try FileManager.default.contentsOfDirectory(atPath: host.ytDlpDir.path).filter { $0.hasPrefix(".staging") }
        #expect(staging.isEmpty)
    }

    @Test("Refuses a version mismatch and a missing required --help flag")
    func smokeTestFailures() async throws {
        let host = try await FakeToolHost()
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.01.01"))
        await #expect(throws: NexusError.self) { try await host.installer().installYtDlp(channel: .stable) }
        let flags = YtDlpArgumentBuilder.requiredHelpFlags.filter { $0 != "--no-plugin-dirs" }
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26", helpFlags: flags))
        do {
            _ = try await host.installer().installYtDlp(channel: .stable)
            Issue.record("expected a failure")
        } catch {
            #expect(error.localizedDescription.contains("--no-plugin-dirs"))
        }
        #expect(host.currentLink("yt-dlp") == nil)
    }

    @Test("Refuses downloads from hosts outside the policy")
    func foreignHost() async throws {
        let host = try await FakeToolHost()
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26"),
                          assetURL: "http://evil.example.invalid/yt-dlp_macos.zip")
        await #expect(throws: NexusError.self) { try await host.installer().installYtDlp(channel: .stable) }
        #expect(throws: NexusError.self) { try ToolSourcePolicy.production.check(URL(string: "http://github.com/x")!) }
        #expect(throws: NexusError.self) { try ToolSourcePolicy.production.check(URL(string: "https://github.com.evil.tld/x")!) }
        #expect(throws: NexusError.self) { try ToolSourcePolicy.production.check(URL(string: "https://u:p@github.com/x")!) }
        try ToolSourcePolicy.production.check(URL(string: "https://release-assets.githubusercontent.com/x")!)
    }

    @Test("Update keeps N-1, rollback swaps back, older versions are pruned")
    func updateRollbackPrune() async throws {
        let host = try await FakeToolHost()
        let installer = host.installer()
        host.publishYtDlp(tag: "2026.10.21", zip: try FakeToolHost.ytDlpZip(version: "2026.10.21"))
        _ = try await installer.installYtDlp(channel: .stable)
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26"))
        #expect(try await installer.checkForUpdates())
        #expect(host.currentLink("yt-dlp") == "2026.10.26")
        #expect(host.versionDirectories("yt-dlp") == ["2026.10.21", "2026.10.26"])
        #expect(try await installer.checkForUpdates() == false)

        try await installer.rollback(.ytDlp)
        #expect(host.currentLink("yt-dlp") == "2026.10.21")
        #expect(try await installer.toolchain().ytDlpVersion == "2026.10.21")

        // Nightly escalation after a "site changed" failure.
        host.publishYtDlp(tag: "2026.11.20.232656", zip: try FakeToolHost.ytDlpZip(version: "2026.11.20.232656"), nightly: true)
        #expect(await installer.refreshEngineAfterSiteChange()) // stable 2026.10.26 is newer than the rolled-back one
        #expect(host.currentLink("yt-dlp") == "2026.10.26")
        let fresh = host.installer()
        #expect(await fresh.refreshEngineAfterSiteChange()) // stable is current → nightly
        #expect(host.currentLink("yt-dlp") == "2026.11.20.232656")
        #expect(try await fresh.toolchain().channel == .nightly)
        #expect(await fresh.refreshEngineAfterSiteChange() == false) // rate-limited (once per 10 minutes)
        // Only the current and the previous version are kept.
        #expect(host.versionDirectories("yt-dlp") == ["2026.10.26", "2026.11.20.232656"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: host.ytDlpDir.path).filter { $0.hasPrefix(".current-") }
        #expect(leftovers.isEmpty)
    }

    @Test("Per-session re-hash sets a modified engine aside")
    func integrityCheck() async throws {
        let host = try await FakeToolHost()
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26"))
        _ = try await host.installer().installYtDlp(channel: .stable)
        let exe = host.ytDlpDir.appendingPathComponent("2026.10.26/yt-dlp_macos")
        let handle = try FileHandle(forWritingTo: exe)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n# tampered\n".utf8))
        try handle.close()

        let nextSession = host.installer()
        await #expect(throws: NexusError.self) { _ = try await nextSession.toolchain() }
        #expect(host.currentLink("yt-dlp") == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: host.ytDlpDir.path)
        #expect(names.contains { $0.hasPrefix(".bad-") })
        let status = await nextSession.toolsStatus()
        #expect(!status.isReady)
        #expect(status[.ytDlp].problem?.contains("safety check") == true)
    }

    @Test("Group- or world-writable tool folders fail the session check")
    func permissionsCheck() async throws {
        let host = try await FakeToolHost()
        host.publishYtDlp(tag: "2026.10.26", zip: try FakeToolHost.ytDlpZip(version: "2026.10.26"))
        _ = try await host.installer().installYtDlp(channel: .stable)
        chmod(host.ytDlpDir.path, 0o777)
        await #expect(throws: NexusError.self) { _ = try await host.installer().toolchain() }
    }

    @Test("Deno: digest + .sha256sum, Developer ID requirement, minimum version 2.3")
    func deno() async throws {
        let host = try await FakeToolHost()
        var zip = ZipBuilder()
        zip.file("deno", Data("not really deno".utf8), mode: 0o755)
        host.publishDeno(tag: "v2.9.8", zip: zip.build())
        let settings = SiteVideoSettings()
        let installer = host.installer(settings: settings)
        #expect(try await installer.installDeno() == .installed(version: "v2.9.8"))
        #expect(host.signatureChecks.last?.0 == "deno")
        #expect(host.signatureChecks.last?.1 == ToolInstaller.denoRequirement)

        host.publishDeno(tag: "v2.2.0", zip: zip.build())
        await #expect(throws: NexusError.self) { try await installer.installDeno() }
        var other = ZipBuilder()
        other.file("deno", Data("other".utf8), mode: 0o755)
        host.publishDeno(tag: "v2.9.9", zip: other.build(), sha256sum: String(repeating: "0", count: 64))
        await #expect(throws: NexusError.self) { try await installer.installDeno() }
        #expect(ToolInstaller.isSupportedDeno("v2.3.0") && ToolInstaller.isSupportedDeno("v3.0.1"))
        #expect(!ToolInstaller.isSupportedDeno("v1.46.3") && !ToolInstaller.isSupportedDeno("nightly"))
    }

    @Test("ffmpeg: SHA-256 files, signed binaries, the same Team ID on every update")
    func ffmpegTrustOnFirstUse() async throws {
        let host = try await FakeToolHost()
        func zips(_ tag: String) -> (Data, Data) {
            var a = ZipBuilder()
            a.file("ffmpeg", Data("ffmpeg \(tag)".utf8), mode: 0o755)
            var b = ZipBuilder()
            b.file("ffprobe", Data("ffprobe \(tag)".utf8), mode: 0o755)
            return (a.build(), b.build())
        }
        let (f1, p1) = zips("1")
        host.publishFFmpeg(ffmpeg: f1, ffprobe: p1)
        var settings = SiteVideoSettings()
        settings.ffmpegSource = .managed
        let installer = host.installer(settings: settings)
        guard case .installed = try await installer.installFFmpeg() else { Issue.record("not installed"); return }
        #expect(await installer.toolsStatus().hasFFmpeg)
        #expect(host.signatureChecks.map(\.0).sorted() == ["ffmpeg", "ffprobe"])
        #expect(host.signatureChecks.allSatisfy { $0.1 == nil })
        // Unchanged checksums: nothing is downloaded again.
        guard case .alreadyCurrent = try await installer.installFFmpeg() else { Issue.record("re-installed"); return }
        let (f2, p2) = zips("2")
        host.publishFFmpeg(ffmpeg: f2, ffprobe: p2)
        host.teamID = "OTHERTEAM2"
        await #expect(throws: NexusError.self) { try await installer.installFFmpeg() }
        host.teamID = "TEAMONE111"
        guard case .installed = try await installer.installFFmpeg() else { Issue.record("not updated"); return }
        #expect(host.versionDirectories("ffmpeg").count == 2)
    }

    @Test("Mach-O arm64 detection: thin, universal, x86_64-only, scripts")
    func machO() {
        func le(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        func be(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.bigEndian) { Array($0) } }
        let thinARM = le(0xFEED_FACF) + le(0x0100_000C) + [UInt8](repeating: 0, count: 24)
        let thinX86 = le(0xFEED_FACF) + le(0x0100_0007) + [UInt8](repeating: 0, count: 24)
        let fat = be(0xCAFE_BABE) + be(2) + be(0x0100_0007) + [UInt8](repeating: 0, count: 16)
            + be(0x0100_000C) + [UInt8](repeating: 0, count: 16)
        let fatX86 = be(0xCAFE_BABE) + be(1) + be(0x0100_0007) + [UInt8](repeating: 0, count: 16)
        #expect(ToolVerifier.containsARM64(header: thinARM))
        #expect(!ToolVerifier.containsARM64(header: thinX86))
        #expect(ToolVerifier.containsARM64(header: fat))
        #expect(!ToolVerifier.containsARM64(header: fatX86))
        #expect(!ToolVerifier.containsARM64(header: Array("#!/bin/sh\n".utf8)))
        #expect(!ToolVerifier.containsARM64(URL(fileURLWithPath: "/nonexistent")))
    }

    @Test("Checksum file parsing")
    func checksumParsing() {
        let hex = String(repeating: "a1", count: 32)
        #expect(ToolVerifier.digestFromAPI("sha256:\(hex.uppercased())") == hex)
        #expect(ToolVerifier.digestFromAPI("sha512:\(hex)") == nil)
        #expect(ToolVerifier.digestFromAPI("sha256:abc") == nil)
        #expect(ToolVerifier.digestFromSums("\(hex)  yt-dlp_macos.zip\n\(String(repeating: "0", count: 64)) *yt-dlp_macos\n",
                                            fileName: "yt-dlp_macos.zip") == hex)
        #expect(ToolVerifier.digestFromSums("\(hex)  yt-dlp_macos", fileName: "yt-dlp_macos.zip") == nil)
        #expect(ToolVerifier.digestFromChecksumFile("\(hex)  ffmpeg.zip\n") == hex)
        #expect(ToolVerifier.digestFromChecksumFile("nothing") == nil)
    }
}
