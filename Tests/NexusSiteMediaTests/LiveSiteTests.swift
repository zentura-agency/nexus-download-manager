import Foundation
import Testing
import NexusCore
import NexusMedia
@testable import NexusSiteMedia

/// Real-world tests against the live sites with the real, downloaded and verified tools.
/// Off by default: run with `NEXUS_LIVE_TESTS=1 swift test --filter LiveSiteTests`.
/// Everything happens under a throwaway folder in /tmp that is deleted at the end; nothing touches
/// the user's Nexus data, settings, browser or cookies. Results are printed as `LIVE|…` lines.
enum Live {
    static let enabled = ProcessInfo.processInfo.environment["NEXUS_LIVE_TESTS"] == "1"
    /// Throwaway folder; `NEXUS_LIVE_ROOT` reuses one across runs (fewer GitHub requests), and
    /// `NEXUS_LIVE_CLEANUP=1` deletes it at the end.
    static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NEXUS_LIVE_ROOT"]
                            ?? "/tmp/nexus-live-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    static let cleanupAtEnd = ProcessInfo.processInfo.environment["NEXUS_LIVE_ROOT"] == nil
        || ProcessInfo.processInfo.environment["NEXUS_LIVE_CLEANUP"] == "1"
    static let paths = AppPaths(root: root)

    static func log(_ parts: Any...) {
        print("LIVE|" + parts.map { "\($0)" }.joined(separator: "|"))
    }

    /// Run options the tests can change (speed limit for the pause test).
    final class Options: @unchecked Sendable {
        private let lock = NSLock()
        private var value = SiteRunOptions()
        func get() -> SiteRunOptions { lock.withLock { value } }
        func set(_ v: SiteRunOptions) { lock.withLock { value = v } }
    }
    static let options = Options()

    static let installer: ToolInstaller = {
        try? paths.createDirectories()
        return ToolInstaller(paths: paths)
    }()
    static let resolver = SiteMediaResolver(toolchains: installer, temporaryRoot: paths.temporaryDirectory,
                                            options: { options.get() }, updater: installer)
    static let handler = SiteMediaDownloadHandler(
        toolchains: installer, options: { options.get() },
        muxer: { v, a, o in try await MediaMuxer().mux(videoURL: v, audioURL: a, outputURL: o) }, updater: installer)

    static func item(_ info: SiteMediaInfo, _ row: SiteFormatRow, name: String, speedLimit: Int64? = nil) throws -> DownloadItem {
        let json = String(decoding: try JSONEncoder().encode(row.variant), as: UTF8.self)
        var item = DownloadItem(kind: .site, source: .media, url: info.pageURL, fileName: name,
                                destinationDirectory: paths.root.appendingPathComponent("Downloads").path,
                                mediaVariantJSON: json)
        item.speedLimit = speedLimit
        return item
    }

    /// `ffprobe` summary: "h264 480x854 | aac | 19.06s | 123456 B".
    static func probe(_ file: URL) async throws -> (video: String?, audio: String?, duration: Double, size: Int64) {
        let tc = try await installer.toolchain()
        let ffprobe = try #require(tc.ffmpegDirectory).appendingPathComponent("ffprobe")
        let p = Process()
        p.executableURL = ffprobe
        p.arguments = ["-v", "error", "-show_entries", "stream=codec_type,codec_name,width,height,bit_rate,sample_rate",
                       "-show_entries", "format=duration", "-of", "json", file.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let streams = json["streams"] as? [[String: Any]] ?? []
        func describe(_ type: String) -> String? {
            guard let s = streams.first(where: { $0["codec_type"] as? String == type }) else { return nil }
            var text = s["codec_name"] as? String ?? "?"
            if let w = s["width"] as? Int, let h = s["height"] as? Int { text += " \(w)x\(h)" }
            if let r = s["sample_rate"] as? String { text += " \(r)Hz" }
            if let b = s["bit_rate"] as? String, let kb = Int(b) { text += " \(kb / 1000)kb/s" }
            return text
        }
        let duration = Double((json["format"] as? [String: Any])?["duration"] as? String ?? "0") ?? 0
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        return (describe("video"), describe("audio"), duration, size)
    }

    /// Command lines of running yt-dlp processes under the test root (to check what they were given).
    static func runningEngineArgs() -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axww", "-o", "args="]
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            .filter { $0.contains(root.path) && $0.contains("yt-dlp_macos") }
    }
}

@Suite("Live site video tests", .serialized, .enabled(if: Live.enabled))
struct LiveSiteTests {
    static let samples: [(site: String, url: String)] = [
        ("YouTube", "https://www.youtube.com/watch?v=jNQXAC9IVRw"),
        ("Dailymotion", "https://www.dailymotion.com/video/x5kesuj"),
        ("Facebook", "https://www.facebook.com/cnn/videos/10155529876156509/"),
        ("Instagram", "https://www.instagram.com/reel/CDUMkliABpa/"),
        ("Instagram (silent)", "https://www.instagram.com/p/BQ0eAlwhDrw/"),
        ("X", "https://x.com/CTVJLaidlaw/status/1600649710662213632"),
    ]

    @Test("1. Install yt-dlp, Deno and ffmpeg from their official releases (verified)")
    func install() async throws {
        let started = Date()
        try await Live.installer.install([.ytDlp, .deno, .ffmpeg])
        let status = await Live.installer.toolsStatus()
        for t in status.tools {
            Live.log("install", t.tool.rawValue, t.isInstalled, t.version ?? "-", t.channel?.rawValue ?? "-", t.problem ?? "")
            #expect(t.isInstalled, "\(t.tool)")
        }
        Live.log("install-seconds", Int(Date().timeIntervalSince(started)))
        let tc = try await Live.installer.toolchain()
        Live.log("toolchain", tc.ytDlpVersion, tc.jsRuntime.map { "\($0)" } ?? "none", tc.hasFFmpeg)
        // Nothing the installer placed carries a quarantine flag that would block it, and nothing is
        // inside an app bundle.
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-r", "-l", Live.paths.toolsDirectory.path]
        let pipe = Pipe()
        xattr.standardOutput = pipe
        try xattr.run()
        let attrs = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        xattr.waitUntilExit()
        #expect(!attrs.contains("com.apple.quarantine"))
        Live.log("quarantine-on-tools", attrs.contains("com.apple.quarantine"))
    }

    @Test("2. Each site: read the qualities, download a video, check it with ffprobe",
          arguments: LiveSiteTests.samples.map(\.url))
    func video(_ url: String) async throws {
        let site = Self.samples.first { $0.url == url }!.site
        let started = Date()
        let info = try await Live.resolver.resolve(pageURL: URL(string: url)!, cookieHeader: nil, userAgent: nil)
        Live.log("resolve", site, "ok", Int(Date().timeIntervalSince(started) * 1000), "ms", info.title.prefix(60),
                 "video-rows=\(info.videoRows.count)", "audio-rows=\(info.audioRows.count)", "notices=\(info.notices.count)")
        for row in info.videoRows + info.audioRows {
            Live.log("row", site, row.mode.rawValue, row.label, row.detail, row.isAvailable, row.sizeBytes ?? -1)
        }
        let available = info.videoRows.filter(\.isAvailable)
        #expect(!available.isEmpty, "\(site) has downloadable video")
        // Smallest video at or under 480p (keeps the test light), else the smallest offered.
        guard let row = available.filter({ ($0.height ?? 9999) <= 480 }).first ?? available.last else { return }
        let out = Live.paths.root.appendingPathComponent("Downloads/\(site.replacingOccurrences(of: " ", with: "_"))-video.\(row.variant.outputExtension)")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let work = Live.paths.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
        let last = LockedProgress()
        let t0 = Date()
        try await Live.handler.download(item: try Live.item(info, row, name: out.lastPathComponent), headers: [], cookies: nil,
                                        workingDirectory: work, outputURL: out) { done, total in last.set(done, total) }
        let result = try await Live.probe(out)
        Live.log("video", site, row.label, "mux=\(row.variant.mux?.rawValue ?? "none")", result.video ?? "NO VIDEO", result.audio ?? "no audio",
                 String(format: "%.2fs", result.duration), result.size, "B", Int(Date().timeIntervalSince(t0)), "s",
                 "progress=\(last.done)/\(last.total.map(String.init) ?? "?")")
        #expect(result.video != nil)
        #expect(result.duration > 0)
        #expect(result.size > 0)
        if site.contains("silent") { #expect(result.audio == nil && row.detail.contains("no sound")) }
    }

    @Test("3. Audio: M4A and MP3 (through ffmpeg) on every site",
          arguments: ["https://www.youtube.com/watch?v=jNQXAC9IVRw", "https://x.com/CTVJLaidlaw/status/1600649710662213632",
                      "https://www.facebook.com/cnn/videos/10155529876156509/", "https://www.dailymotion.com/video/x5kesuj",
                      "https://www.instagram.com/reel/CDUMkliABpa/"])
    func audio(_ url: String) async throws {
        let site = Self.samples.first { $0.url == url }!.site
        let info = try await Live.resolver.resolve(pageURL: URL(string: url)!, cookieHeader: nil, userAgent: nil)
        let rows = info.audioRows.filter(\.isAvailable)
        Live.log("audio-rows", site, rows.map(\.label).joined(separator: ", "))
        #expect(!rows.isEmpty)
        for row in rows where row.variant.audioConvert == "mp3" || row.variant.outputExtension == "m4a" {
            let ext = row.variant.outputExtension
            let out = Live.paths.root.appendingPathComponent("Downloads/\(site)-audio-\(row.id).\(ext)")
            let work = Live.paths.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
            try await Live.handler.download(item: try Live.item(info, row, name: out.lastPathComponent), headers: [], cookies: nil,
                                            workingDirectory: work, outputURL: out) { _, _ in }
            let result = try await Live.probe(out)
            Live.log("audio", site, row.label, ext, result.audio ?? "NO AUDIO", result.video ?? "no video",
                     String(format: "%.2fs", result.duration), result.size, "B")
            #expect(result.audio != nil)
            #expect(result.video == nil, "audio-only file")
            if row.variant.audioConvert == "mp3" { #expect(result.audio?.hasPrefix("mp3") == true) }
        }
    }

    @Test("4. Pause keeps the partial file; resume continues it; cancel stops the engine; no session is ever passed")
    func pauseResumeCancel() async throws {
        let url = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ")! // Big Buck Bunny (Blender, CC BY)
        let info = try await Live.resolver.resolve(pageURL: url, cookieHeader: nil, userAgent: nil)
        let row = try #require(info.videoRows.filter(\.isAvailable).first { ($0.height ?? 0) <= 480 && ($0.height ?? 0) >= 360 }
                               ?? info.videoRows.filter(\.isAvailable).last)
        Live.log("pause-row", row.label, row.sizeBytes ?? -1)
        let out = Live.paths.root.appendingPathComponent("Downloads/bbb.mp4")
        let work = Live.paths.temporaryDirectory.appendingPathComponent("media-pause", isDirectory: true)
        let item = try Live.item(info, row, name: "bbb.mp4")

        // Run 1, limited to 1 MB/s; "pause" (cancel the task, as the engine does) after ≥ 3 MB.
        Live.options.set(SiteRunOptions(limitRateBytesPerSecond: 1_000_000))
        let progress1 = LockedProgress()
        let args = LockedStrings()
        let run1 = Task {
            try await Live.handler.download(item: item, headers: [], cookies: nil, workingDirectory: work, outputURL: out) { d, t in
                progress1.set(d, t)
            }
        }
        var waited = 0.0
        while progress1.done < 3_000_000, waited < 120 {
            try await Task.sleep(nanoseconds: 500_000_000)
            waited += 0.5
            for a in Live.runningEngineArgs() { args.append(a) }
        }
        let pausedAt = progress1.done
        run1.cancel()
        let pauseResult = await run1.result
        let afterPause = Live.runningEngineArgs()
        let parts = (FileManager.default.enumerator(atPath: work.path)?.allObjects as? [String] ?? []).filter { $0.contains(".part") }
        Live.log("pause", "at=\(pausedAt)B", "result=\(pauseResult)", "engine-processes-left=\(afterPause.count)", "part-files=\(parts.count)")
        #expect(pausedAt >= 3_000_000)
        #expect(afterPause.isEmpty, "the engine stops on pause")
        #expect(!parts.isEmpty, "the partial file is kept for resume")

        // What the engine was started with: never a browser cookie store, never --cookies without consent.
        let seen = args.values.first ?? ""
        Live.log("engine-args-sample", seen.contains("--no-cookies-from-browser"), seen.contains("--cookies "),
                 seen.contains("--ignore-config"), seen.contains("--no-plugin-dirs"), seen.contains("--limit-rate"))
        #expect(seen.contains("--no-cookies-from-browser"))
        #expect(!seen.contains("--cookies "))
        #expect(!FileManager.default.fileExists(atPath: work.appendingPathComponent("c").path), "no cookie file without consent")

        // Run 2 (resume), unlimited: the first progress report already includes the earlier bytes.
        Live.options.set(SiteRunOptions())
        let progress2 = LockedProgress()
        try await Live.handler.download(item: item, headers: [], cookies: nil, workingDirectory: work, outputURL: out) { d, t in
            progress2.set(d, t)
        }
        let result = try await Live.probe(out)
        Live.log("resume", "first-report=\(progress2.first)B", "paused-at=\(pausedAt)B", "final=\(result.size)B",
                 result.video ?? "?", result.audio ?? "?", String(format: "%.1fs", result.duration))
        #expect(progress2.first >= pausedAt / 2, "resumed from the partial file, not from zero")
        #expect(result.video != nil && result.duration > 500)

        // Cancel: start again into a fresh folder and cancel at once; the engine must be gone.
        let work3 = Live.paths.temporaryDirectory.appendingPathComponent("media-cancel", isDirectory: true)
        let run3 = Task {
            try await Live.handler.download(item: item, headers: [], cookies: nil, workingDirectory: work3,
                                            outputURL: Live.paths.root.appendingPathComponent("Downloads/cancel.mp4")) { _, _ in }
        }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        run3.cancel()
        let cancelResult = await run3.result
        let left = Live.runningEngineArgs()
        Live.log("cancel", "result=\(cancelResult)", "engine-processes-left=\(left.count)")
        #expect(left.isEmpty)
        if case .success = cancelResult { Issue.record("cancel should stop the download") }
    }

    @Test("5. Unavailable, private and unsupported content gives a plain message (no bypass)",
          arguments: ["https://www.dailymotion.com/video/x2iuewm", "https://www.youtube.com/watch?v=aaaaaaaaaaa",
                      "https://example.com/video/1"])
    func errors(_ url: String) async throws {
        do {
            let info = try await Live.resolver.resolve(pageURL: URL(string: url)!, cookieHeader: nil, userAgent: nil)
            Live.log("error-case", url, "UNEXPECTED SUCCESS", info.title)
            Issue.record("expected an error for \(url)")
        } catch let NexusError.siteMedia(kind, message) {
            Live.log("error-case", url, kind.rawValue, message)
        } catch {
            Live.log("error-case", url, "other", "\(error)")
        }
    }

    @Test("6. Updates: up to date; nightly installs verified; rollback; a tampered engine is set aside and reinstalled")
    func updatesAndIntegrity() async throws {
        let changed = try await Live.installer.checkForUpdates()
        Live.log("check-for-updates", "changed=\(changed)")
        let before = await Live.installer.toolsStatus()[.ytDlp].version ?? "?"
        let nightly = try await Live.installer.installYtDlp(channel: .nightly)
        let afterNightly = await Live.installer.toolsStatus()[.ytDlp]
        Live.log("nightly", "\(nightly)", afterNightly.version ?? "?", afterNightly.channel?.rawValue ?? "?")
        let info = try await Live.resolver.resolve(pageURL: URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!,
                                                   cookieHeader: nil, userAgent: nil)
        Live.log("nightly-resolve", info.videoRows.count)
        try await Live.installer.rollback(.ytDlp)
        let rolled = await Live.installer.toolsStatus()[.ytDlp].version ?? "?"
        Live.log("rollback", "before=\(before)", "rolled-back-to=\(rolled)")
        #expect(rolled == before)

        // Tamper with the installed engine (in the throwaway folder) and start a fresh installer.
        let tc = try await Live.installer.toolchain()
        let handle = try FileHandle(forWritingTo: tc.ytDlp)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0x00]))
        try handle.close()
        let fresh = ToolInstaller(paths: Live.paths)
        do {
            _ = try await fresh.toolchain()
            Issue.record("a tampered engine must not run")
            Live.log("tamper", "NOT DETECTED")
        } catch {
            let status = await fresh.toolsStatus()[.ytDlp]
            Live.log("tamper", "refused", status.isInstalled, status.problem ?? "")
            #expect(!status.isInstalled)
        }
        _ = try await fresh.installYtDlp(channel: .stable)
        _ = try await fresh.toolchain()
        Live.log("reinstall-after-tamper", await fresh.toolsStatus()[.ytDlp].version ?? "?")
    }

    @Test("7. Playlists and channels: listed flat, every entry is a video page, one entry downloads like the chooser's",
          arguments: ["https://www.youtube.com/@NASA/shorts", "https://www.youtube.com/@jawed",
                      "https://www.dailymotion.com/playlist/x6hynp"])
    func playlist(_ raw: String) async throws {
        let match = try #require(SitePageClassifier.playlist(URL(string: raw)!))
        let started = Date()
        let list = try await Live.resolver.resolvePlaylist(pageURL: match.canonicalURL)
        Live.log("playlist", match.site.rawValue, match.canonicalURL.absoluteString, list.title.prefix(60),
                 "entries=\(list.entries.count)", "total=\(list.totalCount ?? -1)", "skipped=\(list.skippedCount)",
                 Int(Date().timeIntervalSince(started) * 1000), "ms")
        #expect(!list.entries.isEmpty)
        #expect(list.entries.count <= YtDlpArgumentBuilder.maxPlaylistItems)
        #expect(list.entries.map(\.index) == Array(1...list.entries.count), "numbered in order")
        for entry in list.entries.prefix(3) {
            Live.log("entry", entry.index, entry.url.absoluteString, entry.title.prefix(50), entry.durationSeconds ?? -1)
        }
        #expect(list.entries.allSatisfy { SitePageClassifier.classify($0.url)?.site == match.site }, "each entry is a single video page")

        // The shortest of the first ten, with the variant the playlist chooser builds for "Video, up to 360p"
        // (MediaSheetViewModel.playlistVariant): formats are chosen when the item starts.
        let entry = try #require(list.entries.prefix(10).min { ($0.durationSeconds ?? .infinity) < ($1.durationSeconds ?? .infinity) })
        let variant = MediaVariant(id: "playlist-video", kind: .sitePage, url: entry.url, height: 360, outputExtension: "mp4",
                                   label: "Up to 360p", pageURL: entry.url, formatSelector: "bv+ba/b/bv",
                                   fallbackSelector: "bv+ba/b/bv", mux: .ffmpeg, audioOnly: false, mergeFormat: "mp4",
                                   remuxVideo: "mp4", formatSort: "res:360,vcodec:h264,acodec:aac,ext:mp4:m4a")
        let name = "playlist-\(match.site.rawValue)-\(entry.index).mp4"
        let item = DownloadItem(kind: .site, source: .media, url: entry.url, fileName: name,
                                destinationDirectory: Live.paths.root.appendingPathComponent("Downloads").path,
                                mediaVariantJSON: String(decoding: try JSONEncoder().encode(variant), as: UTF8.self))
        let out = Live.paths.root.appendingPathComponent("Downloads/\(name)")
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let work = Live.paths.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
        try await Live.handler.download(item: item, headers: [], cookies: nil, workingDirectory: work, outputURL: out) { _, _ in }
        let result = try await Live.probe(out)
        Live.log("playlist-video", match.site.rawValue, entry.title.prefix(40), result.video ?? "NO VIDEO", result.audio ?? "no audio",
                 String(format: "%.2fs", result.duration), result.size, "B")
        #expect(result.video != nil)
        #expect(result.duration > 0)
        // "Up to 360p" counts the smaller side, so a portrait short is at most 360 wide.
        if let dims = result.video?.split(separator: " ").dropFirst().first?.split(separator: "x"),
           let w = Int(dims.first ?? ""), let h = Int(dims.last ?? "") {
            #expect(min(w, h) <= 360, "resolution class respected")
        }
    }

    @Test("8. A page on any other site goes to the engine without a session; its video downloads",
          arguments: ["https://www.w3schools.com/html/html5_video.asp"])
    func anySitePage(_ raw: String) async throws {
        let page = URL(string: raw)!
        let match = try #require(SitePageClassifier.pageForSiteEngine(page))
        #expect(match.site == .web)
        #expect(SiteKind.web.cookieDomains.isEmpty, "never a browser session for other sites")
        let info = try await Live.resolver.resolve(pageURL: match.canonicalURL, cookieHeader: nil, userAgent: nil)
        Live.log("web-resolve", raw, info.title.prefix(60), "video-rows=\(info.videoRows.count)", "audio-rows=\(info.audioRows.count)",
                 info.playlist.map { "playlist=\($0.entries.count)" } ?? "single")
        // A page with several videos opens the playlist chooser, like a playlist (MediaSheetViewModel.loadSite).
        // The first one downloads with the variant the chooser builds for the default "Video, up to 1080p" in
        // compatible MP4 (MediaSheetViewModel.playlistVariant). A page with one video offers its quality rows.
        var jobs: [(item: DownloadItem, out: URL, choice: String)] = []
        if let list = info.playlist, !list.entries.isEmpty {
            for e in list.entries {
                Live.log("web-entry", e.index, e.url.absoluteString, e.title.prefix(60), "position=\(e.pagePosition.map(String.init) ?? "-")",
                         "saved-as=\(e.itemAddress.absoluteString)")
            }
            // The first two, the way the chooser saves them: made from the entry's page (for a video
            // without one, the page plus its position), saved under the entry's own address, so the
            // second is a different download, not a copy of the first.
            for entry in list.entries.prefix(2) {
                var variant = MediaVariant(id: "playlist-video", kind: .sitePage, url: entry.url, height: 1080, outputExtension: "mp4",
                                           label: "Up to 1080p", pageURL: entry.url, formatSelector: "bv+ba/b/bv",
                                           fallbackSelector: "bv+ba/b/bv", mux: .ffmpeg, audioOnly: false, mergeFormat: "mp4",
                                           remuxVideo: "mp4", formatSort: "res:1080,vcodec:h264,acodec:aac,ext:mp4:m4a")
                variant.playlistIndex = entry.pagePosition
                let out = Live.paths.root.appendingPathComponent("Downloads/web-entry-\(entry.index).mp4")
                let item = DownloadItem(kind: .site, source: .media, url: entry.itemAddress, fileName: out.lastPathComponent,
                                        destinationDirectory: out.deletingLastPathComponent().path,
                                        mediaVariantJSON: String(decoding: try JSONEncoder().encode(variant), as: UTF8.self))
                jobs.append((item, out, "entry \(entry.index), \(variant.label)"))
            }
        } else {
            let row = try #require(info.videoRows.filter(\.isAvailable).last, "a video was found on the page")
            let out = Live.paths.root.appendingPathComponent("Downloads/web-video.\(row.variant.outputExtension)")
            jobs.append((try Live.item(info, row, name: out.lastPathComponent), out, row.label))
        }
        var results: [(video: String?, audio: String?, duration: Double, size: Int64)] = []
        for job in jobs {
            try FileManager.default.createDirectory(at: job.out.deletingLastPathComponent(), withIntermediateDirectories: true)
            let work = Live.paths.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
            try await Live.handler.download(item: job.item, headers: [], cookies: nil, workingDirectory: work, outputURL: job.out) { _, _ in }
            let result = try await Live.probe(job.out)
            Live.log("web-video", job.choice, result.video ?? "NO VIDEO", result.audio ?? "no audio",
                     String(format: "%.2fs", result.duration), result.size, "B")
            #expect(result.video != nil)
            #expect(result.duration > 0)
            results.append(result)
        }
        #expect(results.count == jobs.count, "every chosen video downloads (none is taken for a duplicate)")
        #expect(Set(jobs.map(\.item.url)).count == jobs.count, "each chosen video is saved under an address of its own")
    }

    @Test("9. Clean up the throwaway folder")
    func cleanup() throws {
        let left = Live.runningEngineArgs()
        Live.log("cleanup", "engine-processes-left=\(left.count)", "delete=\(Live.cleanupAtEnd)")
        #expect(left.isEmpty)
        guard Live.cleanupAtEnd else { return }
        try FileManager.default.removeItem(at: Live.root)
        #expect(!FileManager.default.fileExists(atPath: Live.root.path))
    }
}

final class LockedProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _done: Int64 = 0, _total: Int64?, _first: Int64 = -1
    func set(_ d: Int64, _ t: Int64?) { lock.withLock { _done = d; _total = t; if _first < 0 { _first = d } } }
    var done: Int64 { lock.withLock { _done } }
    var total: Int64? { lock.withLock { _total } }
    var first: Int64 { lock.withLock { max(0, _first) } }
}

final class LockedStrings: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [String] = []
    func append(_ s: String) { lock.withLock { _values.append(s) } }
    var values: [String] { lock.withLock { _values } }
}
