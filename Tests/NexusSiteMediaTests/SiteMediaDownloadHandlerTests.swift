import Darwin
import Foundation
import NexusCore
import NexusMedia
import NexusTestSupport
import Testing
@testable import NexusSiteMedia

@Suite("SiteMediaDownloadHandler", .serialized)
struct SiteMediaDownloadHandlerTests {
    static let quick = ChildTerminationPolicy(interruptGrace: 1, terminateGrace: 0.5)
    static let page = URL(string: "https://www.youtube.com/watch?v=BaW_jenozKc")!

    func item(selector: String, mux: SiteMuxMode = .none, ext: String = "mp4", estimate: Int64? = nil,
              audioID: String? = nil, userAgent: String? = "Mozilla/5.0 (Test)", page: URL? = nil) -> DownloadItem {
        let page = page ?? Self.page
        let variant = MediaVariant(id: "v", kind: .sitePage, url: page, estimatedSizeBytes: estimate,
                                   outputExtension: ext, label: "1080p", pageURL: page, formatSelector: selector,
                                   audioFormatID: audioID, mux: mux)
        let json = String(decoding: try! JSONEncoder().encode(variant), as: UTF8.self)
        return DownloadItem(kind: .site, source: .media, url: page, fileName: "Video.\(ext)",
                            destinationDirectory: "/tmp", userAgent: userAgent, mediaVariantJSON: json)
    }

    static let instagramPage = URL(string: "https://www.instagram.com/reel/Chunk8-jurw/")!

    func handler(_ engine: FakeEngine, muxer: SiteMuxFunction? = nil, updater: (any SiteEngineUpdating)? = nil,
                 toolchain: SiteToolchain? = nil) -> SiteMediaDownloadHandler {
        SiteMediaDownloadHandler(toolchains: FixedToolchain(value: toolchain ?? engine.toolchain), muxer: muxer,
                                 updater: updater, termination: Self.quick)
    }

    struct Dirs {
        let work: URL
        let output: URL
    }

    func dirs(_ engine: FakeEngine) throws -> Dirs {
        let work = engine.root.appendingPathComponent("Temp/media-1", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dest = engine.root.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        return Dirs(work: work, output: dest.appendingPathComponent("Video.mp4.nexuspartial"))
    }

    @Test("A single-file selection reaches the output; progress is reported; only the allowed environment is passed")
    func singleFile() async throws {
        let engine = try FakeEngine()
        let payload = DeterministicData.bytes(count: 200_000)
        try engine.prepareDownload([("18", "mp4", payload)])
        let d = try dirs(engine)
        let log = ProgressLog()
        try await handler(engine).download(item: item(selector: "18/b[height<=360]", estimate: 150_000), headers: [],
                                           workingDirectory: d.work, outputURL: d.output) { log.record($0, $1) }
        #expect(try Data(contentsOf: d.output) == payload)
        #expect(log.all.last.map { $0.0 == 200_000 && $0.1 == 200_000 } == true)
        #expect(log.all.contains { $0.0 == 100_000 })
        #expect(log.all.allSatisfy { entry in entry.1.map { total in entry.0 <= total } ?? true })
        let runs = engine.argvRuns()
        #expect(runs.count == 1)
        let argv = try #require(runs.first)
        #expect(argv[argv.firstIndex(of: "-f")! + 1] == "18/b[height<=360]")
        #expect(argv.last == Self.page.absoluteString)
        let env = (engine.records("env").first ?? "").split(separator: "\n").compactMap { $0.split(separator: "=").first.map(String.init) }
        let allowed: Set<String> = ["PATH", "HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "TMPDIR", "YTDLP_NO_PLUGINS",
                                    "PYTHONIOENCODING", "LANG", "LC_ALL"]
        #expect(Set(env).subtracting(["PWD", "SHLVL", "_", "OLDPWD"]) == allowed)
        #expect(engine.records("env").first?.contains("TMPDIR=\(d.work.path)/tmp") == true)
        // `ls /dev/fd` opens 3 and 4 itself on macOS 27; a leaked descriptor would show up as 5+.
        let fds = Set(engine.records("fds").first?.split(separator: "\n").map(String.init) ?? [])
        #expect(fds.isSubset(of: ["0", "1", "2", "3", "4"]), "\(fds)")
        // The working folders are private.
        for sub in ["out", "tmp"] {
            let mode = (try FileManager.default.attributesOfItem(atPath: d.work.appendingPathComponent(sub).path)[.posixPermissions] as? NSNumber)?.intValue
            #expect(mode == 0o700)
        }
    }

    @Test("Cookies go to a 0600 file named in argv (never their value) and the file is deleted afterwards")
    func cookieLifecycle() async throws {
        let engine = try FakeEngine()
        try engine.prepareDownload([("18", "mp4", Data("x".utf8))])
        let d = try dirs(engine)
        // Instagram: the session is used from the first run (YouTube starts without it; see below).
        try await handler(engine).download(item: item(selector: "18", page: Self.instagramPage), headers: [],
                                           cookies: "SID=topsecret; HSID=x",
                                           workingDirectory: d.work, outputURL: d.output) { _, _ in }
        let seen = try #require(engine.records("cookies-seen").first)
        #expect(seen.contains(".instagram.com\tTRUE\t/\tTRUE\t"))
        #expect(seen.contains("SID\ttopsecret"))
        #expect(engine.records("cookies-mode").first?.hasPrefix("-rw-------") == true)
        let argv = try #require(engine.argvRuns().first)
        #expect(argv[argv.firstIndex(of: "--cookies")! + 1] == d.work.appendingPathComponent("c/cookies.txt").path)
        #expect(argv[argv.firstIndex(of: "--add-headers")! + 1] == "User-Agent:Mozilla/5.0 (Test)")
        #expect(!argv.contains { $0.contains("topsecret") })
        #expect(!FileManager.default.fileExists(atPath: d.work.appendingPathComponent("c/cookies.txt").path))
    }

    @Test("YouTube starts without the session; it is added only after a sign-in style error (yt-dlp #17812)")
    func youtubeNoCookiesFirst() async throws {
        let engine = try FakeEngine()
        try engine.prepareDownload([("18", "mp4", Data("x".utf8))])
        try engine.write("stderr-without-cookies.txt", "ERROR: [youtube] jNQXAC9IVRw: Sign in to confirm you're not a bot.\n")
        let d = try dirs(engine)
        try await handler(engine).download(item: item(selector: "18"), headers: [], cookies: "SID=s",
                                           workingDirectory: d.work, outputURL: d.output) { _, _ in }
        let runs = engine.argvRuns()
        #expect(runs.count == 2)
        #expect(!runs[0].contains("--cookies"), "first run without the session")
        #expect(runs[1].contains("--cookies"), "then with it, after the bot check")
    }

    @Test("Speed limit: the lower of the global and the per-download limit")
    func speedLimit() {
        #expect(SiteMediaDownloadHandler.effectiveLimit(global: nil, item: nil) == nil)
        #expect(SiteMediaDownloadHandler.effectiveLimit(global: 0, item: 0) == nil)
        #expect(SiteMediaDownloadHandler.effectiveLimit(global: 500_000, item: nil) == 500_000)
        #expect(SiteMediaDownloadHandler.effectiveLimit(global: 500_000, item: 100_000) == 100_000)
        #expect(SiteMediaDownloadHandler.effectiveLimit(global: 0, item: 100_000) == 100_000)
    }

    @Test("Pause: SIGINT reaches the group, .part files stay, cookies are deleted; resume re-runs the same -o/-P")
    func pauseAndResume() async throws {
        let engine = try FakeEngine()
        try engine.write("mode", "hang")
        let d = try dirs(engine)
        let h = handler(engine)
        let pausedItem = item(selector: "137+140/bv*+ba", mux: .ffmpeg, audioID: "140")
        let ffmpegToolchain = SiteToolchain(ytDlp: engine.executable, ytDlpVersion: "t", ffmpegDirectory: engine.root,
                                            runtimeDirectory: engine.runtime)
        let task = Task {
            try await handler(engine, toolchain: ffmpegToolchain).download(
                item: pausedItem, headers: [], cookies: "SID=abc", workingDirectory: d.work, outputURL: d.output) { _, _ in }
        }
        #expect(await eventually { engine.exists("grandchild.pid") })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(engine.exists("sigint"))
        let part = d.work.appendingPathComponent("tmp/nexus.137.mp4.part")
        #expect(FileManager.default.fileExists(atPath: part.path))
        #expect(!FileManager.default.fileExists(atPath: d.work.appendingPathComponent("c/cookies.txt").path))
        let grandchild = pid_t(engine.read("grandchild.pid")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        #expect(grandchild > 0)
        #expect(await eventually(timeout: 3) { !processIsAlive(grandchild) })
        _ = h

        // Resume.
        try engine.write("mode", "ok")
        try engine.prepareDownload([("137", "mp4", Data("merged".utf8))])
        try await handler(engine, toolchain: ffmpegToolchain).download(
            item: pausedItem, headers: [], cookies: "SID=abc", workingDirectory: d.work, outputURL: d.output) { _, _ in }
        #expect(try String(contentsOf: d.output, encoding: .utf8) == "merged")
        let runs = engine.argvRuns()
        #expect(runs.count == 2)
        func value(_ argv: [String], after flag: String) -> [String] {
            argv.indices.filter { argv[$0] == flag && $0 + 1 < argv.count }.map { argv[$0 + 1] }
        }
        #expect(value(runs[0], after: "-o") == value(runs[1], after: "-o"))
        #expect(value(runs[0], after: "-P") == value(runs[1], after: "-P"))
        #expect(runs[0] == runs[1])
    }

    @Test("A child that ignores SIGINT and SIGTERM is killed on pause")
    func stubbornChild() async throws {
        let engine = try FakeEngine()
        try engine.write("mode", "stubborn")
        let d = try dirs(engine)
        let task = Task {
            try await handler(engine).download(item: item(selector: "18"), headers: [], workingDirectory: d.work,
                                               outputURL: d.output) { _, _ in }
        }
        #expect(await eventually { engine.exists("grandchild.pid") })
        let started = Date()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(started) < 6)
        let grandchild = pid_t(engine.read("grandchild.pid")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        #expect(await eventually(timeout: 3) { !processIsAlive(grandchild) })
    }

    @Test("A reported file outside the work folder is rejected and never moved")
    func outsidePathRejected() async throws {
        let engine = try FakeEngine()
        try engine.write("mode", "outside")
        let d = try dirs(engine)
        await #expect(throws: NexusError.siteMedia(.outputRejected, StderrClassifier.message(for: .outputRejected, site: nil))) {
            try await handler(engine).download(item: item(selector: "18"), headers: [], workingDirectory: d.work,
                                               outputURL: d.output) { _, _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: d.output.path))
        #expect(engine.exists("evil.mp4"))
    }

    @Test("A symlink in out/ pointing outside is rejected")
    func symlinkEscapeRejected() throws {
        let folder = try TempFolder()
        let out = folder.url.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let outside = folder.url.appendingPathComponent("secret.txt")
        try Data("s".utf8).write(to: outside)
        let link = out.appendingPathComponent("nexus.18.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(throws: NexusError.self) {
            _ = try SiteMediaDownloadHandler.checkedFinalFiles([link.path], outDirectory: out)
        }
        #expect(throws: NexusError.self) {
            _ = try SiteMediaDownloadHandler.checkedFinalFiles([out.path + "/../secret.txt"], outDirectory: out)
        }
        #expect(throws: NexusError.self) { _ = try SiteMediaDownloadHandler.checkedFinalFiles([], outDirectory: out) }
    }

    @Test("Compatible mode: separate H.264 and AAC files are combined with AVFoundation (MediaMuxer)")
    func avfoundationMux() async throws {
        let engine = try FakeEngine()
        let video = engine.root.appendingPathComponent("src-video.mp4")
        let audio = engine.root.appendingPathComponent("src-audio.m4a")
        try await TestMediaFactory.makeH264Video(at: video)
        try await TestMediaFactory.makeAACAudio(at: audio)
        try engine.prepareDownload(files: [("137", "mp4", video), ("140", "m4a", audio)])
        let d = try dirs(engine)
        let muxer = MediaMuxer()
        try await handler(engine, muxer: { v, a, o in try await muxer.mux(videoURL: v, audioURL: a, outputURL: o) }).download(
            item: item(selector: "137/bv[ext=mp4],140/ba[ext=m4a]", mux: .avfoundation, audioID: "140"),
            headers: [], workingDirectory: d.work, outputURL: d.output) { _, _ in }
        // The engine renames the .nexuspartial output later; AVFoundation needs a real extension to open it.
        let inspected = engine.root.appendingPathComponent("inspected.mp4")
        try FileManager.default.copyItem(at: d.output, to: inspected)
        let counts = try await TestMediaFactory.trackCounts(of: inspected)
        #expect(counts.video == 1)
        #expect(counts.audio == 1)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: d.work.appendingPathComponent("out").path)
        #expect(leftovers.isEmpty)
    }

    @Test("When combining fails, both tracks are kept next to the output and the error names them")
    func muxFailureKeepsTracks() async throws {
        let engine = try FakeEngine()
        try engine.prepareDownload([("137", "mp4", Data("v".utf8)), ("140", "m4a", Data("a".utf8))])
        let d = try dirs(engine)
        let failing: SiteMuxFunction = { _, _, _ in throw NexusError.unsupported("no tracks") }
        do {
            try await handler(engine, muxer: failing).download(
                item: item(selector: "137,140", mux: .avfoundation, audioID: "140"), headers: [],
                workingDirectory: d.work, outputURL: d.output) { _, _ in }
            Issue.record("expected a failure")
        } catch let error as NexusError {
            #expect(error.localizedDescription.contains("separate tracks were saved"))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: d.output.deletingLastPathComponent().path).sorted()
        #expect(names == ["Video.mp4.audio.m4a", "Video.mp4.video.mp4"])
    }

    @Test("Failures are classified; exit 2 is internal; ffmpeg selections need ffmpeg")
    func failures() async throws {
        let engine = try FakeEngine()
        let d = try dirs(engine)
        try engine.write("mode", "fail")
        try engine.write("stderr.txt", "ERROR: [youtube] BaW_jenozKc: Sign in to confirm your age. This video may be inappropriate for some users.\n")
        await #expect(throws: NexusError.siteMedia(.loginRequired, "YouTube requires you to be signed in to view this.")) {
            try await handler(engine).download(item: item(selector: "18"), headers: [], workingDirectory: d.work,
                                               outputURL: d.output) { _, _ in }
        }
        try engine.write("stderr.txt", "ERROR: [youtube] BaW_jenozKc: This video is DRM protected\n")
        await #expect(throws: NexusError.protectedContent("this video uses DRM")) {
            try await handler(engine).download(item: item(selector: "18"), headers: [], workingDirectory: d.work,
                                               outputURL: d.output) { _, _ in }
        }
        try engine.write("exit-code", "2")
        try engine.write("stderr.txt", "yt-dlp: error: no such option: --bogus\n")
        await #expect(throws: NexusError.siteMedia(.internalError, StderrClassifier.message(for: .internalError, site: nil))) {
            try await handler(engine).download(item: item(selector: "18"), headers: [], workingDirectory: d.work,
                                               outputURL: d.output) { _, _ in }
        }
        await #expect(throws: NexusError.siteMedia(.needsFFmpeg, "This quality needs the ffmpeg component.")) {
            try await handler(engine).download(item: item(selector: "137+140", mux: .ffmpeg), headers: [],
                                               workingDirectory: d.work, outputURL: d.output) { _, _ in }
        }
    }

    @Test("Site changed: the engine is updated once and the run retried; a 403 is retried once")
    func recovery() async throws {
        let engine = try FakeEngine()
        let d = try dirs(engine)
        try engine.prepareDownload([("18", "mp4", Data("ok".utf8))])
        try engine.write("mode", "fail")
        try engine.write("stderr.txt", "ERROR: [youtube] x: Unable to extract yt initial data; please report this issue on  https://github.com/yt-dlp/yt-dlp/issues?q= . Confirm you are on the latest version using  yt-dlp -U\n")
        let updater = FakeUpdater(result: true, onRefresh: {
            try? FileManager.default.removeItem(at: engine.binDirectory.appendingPathComponent("stderr.txt"))
            try? Data("ok".utf8).write(to: engine.binDirectory.appendingPathComponent("mode"))
        })
        try await handler(engine, updater: updater).download(item: item(selector: "18"), headers: [],
                                                              workingDirectory: d.work, outputURL: d.output) { _, _ in }
        #expect(updater.callCount == 1)
        #expect(engine.argvRuns().count == 2)

        // No newer engine: a plain "try later" message, no endless retries.
        let engine2 = try FakeEngine()
        let d2 = try dirs(engine2)
        try engine2.write("mode", "fail")
        try engine2.write("stderr.txt", "ERROR: [facebook] 1: Cannot parse data; please report this issue\n")
        let noUpdate = FakeUpdater(result: false)
        await #expect(throws: NexusError.siteMedia(.siteChanged, SiteMediaResolver.siteChangedFinalMessage)) {
            try await handler(engine2, updater: noUpdate).download(item: item(selector: "18"), headers: [],
                                                                   workingDirectory: d2.work, outputURL: d2.output) { _, _ in }
        }
        #expect(noUpdate.callCount == 1)
        #expect(engine2.argvRuns().count == 1)

        try engine2.write("stderr.txt", "ERROR: unable to download video data: HTTP Error 403: Forbidden\n")
        await #expect(throws: NexusError.siteMedia(.forbidden, "The site refused the download.")) {
            try await handler(engine2).download(item: item(selector: "18"), headers: [], workingDirectory: d2.work,
                                                outputURL: d2.output) { _, _ in }
        }
        #expect(engine2.argvRuns().count == 3)
    }

    @Test("Items without a stored site selection are refused; the handler only takes .site")
    func selectionRequired() async throws {
        let engine = try FakeEngine()
        let d = try dirs(engine)
        var bad = item(selector: "18")
        bad.mediaVariantJSON = nil
        await #expect(throws: NexusError.self) {
            try await handler(engine).download(item: bad, headers: [], workingDirectory: d.work, outputURL: d.output) { _, _ in }
        }
        let h = handler(engine)
        #expect(h.canHandle(.site))
        #expect(!h.canHandle(.hls) && !h.canHandle(.http) && !h.canHandle(.dash))
        #expect(engine.argvRuns().isEmpty)
    }
}
