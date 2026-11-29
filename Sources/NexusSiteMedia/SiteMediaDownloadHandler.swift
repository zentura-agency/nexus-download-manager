import Foundation
import NexusCore

/// Combines a video-only and an audio-only file (AVFoundation passthrough in the app:
/// `NexusMedia.MediaMuxer().mux`). Injected so this module stays independent of NexusMedia.
public typealias SiteMuxFunction = @Sendable (_ video: URL, _ audio: URL, _ output: URL) async throws -> Void

/// Downloads `.site` items by delegating the transfer to yt-dlp ("delegated mode").
///
/// - Work folder layout (the engine's private `media-<id>` folder): `out/` final files,
///   `tmp/` partial files (`.part`, `.part-Frag*`, `.ytdl`), `c/cookies.txt` (0600, deleted on
///   every path).
/// - Progress: `NXP` lines are aggregated per format into `progress(done, total)`.
/// - Pause/cancel: cancelling the task sends SIGINT to the engine's process group, then SIGTERM,
///   then SIGKILL; `tmp/` is kept so a resumed run continues (constant `-o`/`-P`). Cancel cleanup
///   of the folder is done by the engine.
/// - Output: every `NXF` path is resolved with `realpath` and must be inside `out/`. Compatible-mode
///   selections (`mux == .avfoundation`) are combined with the injected muxer; when that fails both
///   tracks are kept next to the output and an error names them.
/// - Failures are classified (``StderrClassifier``). "Site changed" updates the engine once and
///   retries; a 403 is retried once (fresh URLs); "no formats" with cookies retries without.
public struct SiteMediaDownloadHandler: SiteMediaDownloadHandling {
    private let toolchains: any SiteToolchainProviding
    private let options: @Sendable () async -> SiteRunOptions
    private let muxer: SiteMuxFunction?
    private let updater: (any SiteEngineUpdating)?
    private let termination: ChildTerminationPolicy

    public init(toolchains: any SiteToolchainProviding,
                options: @escaping @Sendable () async -> SiteRunOptions = { SiteRunOptions() },
                muxer: SiteMuxFunction?, updater: (any SiteEngineUpdating)? = nil,
                termination: ChildTerminationPolicy = .standard) {
        self.toolchains = toolchains
        self.options = options
        self.muxer = muxer
        self.updater = updater
        self.termination = termination
    }

    public func canHandle(_ kind: DownloadKind) -> Bool { kind == .site }

    public func download(item: DownloadItem, headers: [HTTPHeader], workingDirectory: URL, outputURL: URL,
                         progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        try await download(item: item, headers: headers, cookies: nil, workingDirectory: workingDirectory,
                           outputURL: outputURL, progress: progress)
    }

    public func download(item: DownloadItem, headers: [HTTPHeader], cookies: String?, workingDirectory: URL,
                         outputURL: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        let selection = try Self.selection(of: item)
        let page = try YtDlpArgumentBuilder.validatedPage(selection.pageURL ?? item.url)
        let cookieHeader = cookies?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        // Like the resolver: YouTube runs without the session first (logged-in runs can be served
        // DRM-only formats, yt-dlp #17812); the session is added only after a sign-in style error.
        var useCookies = cookieHeader != nil && page.site != .youtube
        var updated = false
        var retried403 = false
        for _ in 0..<4 {
            do {
                try await attempt(item: item, selection: selection, page: page,
                                  cookies: useCookies ? cookieHeader : nil, workingDirectory: workingDirectory,
                                  outputURL: outputURL, progress: progress)
                return
            } catch NexusError.siteMedia(let kind, let message) {
                switch kind {
                case .forbidden where !retried403:
                    retried403 = true
                    continue
                case .loginRequired, .botCheck, .noAccess:
                    guard !useCookies, cookieHeader != nil else { throw NexusError.siteMedia(kind, message) }
                    useCookies = true
                    continue
                case .noFormats where useCookies:
                    useCookies = false
                    continue
                case .siteChanged:
                    if !updated, let updater {
                        updated = true
                        if await updater.refreshEngineAfterSiteChange() { continue }
                    }
                    throw NexusError.siteMedia(.siteChanged, SiteMediaResolver.siteChangedFinalMessage)
                default:
                    throw NexusError.siteMedia(kind, message)
                }
            }
        }
        throw NexusError.siteMedia(.unknown, StderrClassifier.message(for: .unknown, site: page.site))
    }

    /// The lower of the global and the per-download speed limit (nil or 0 = unlimited).
    static func effectiveLimit(global: Int64?, item: Int64?) -> Int64? {
        [global, item].compactMap { $0 }.filter { $0 > 0 }.min()
    }

    /// The stored site selection (kind `.sitePage` with a format selector).
    static func selection(of item: DownloadItem) throws -> MediaVariant {
        guard let json = item.mediaVariantJSON, !json.isEmpty,
              let variant = try? JSONDecoder().decode(MediaVariant.self, from: Data(json.utf8)),
              variant.kind == .sitePage, variant.formatSelector != nil else {
            throw NexusError.invalidArgument("this site download has no stored quality choice")
        }
        return variant
    }

    // MARK: One run

    private func attempt(item: DownloadItem, selection: MediaVariant, page: SitePageMatch, cookies: String?,
                         workingDirectory work: URL, outputURL: URL,
                         progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        let toolchain = try await toolchains.toolchain()
        if (selection.mux == .ffmpeg || selection.audioConvert != nil), !toolchain.hasFFmpeg {
            throw NexusError.siteMedia(.needsFFmpeg, StderrClassifier.message(for: .needsFFmpeg, site: page.site))
        }
        try toolchain.prepareRuntimeDirectories()
        let out = work.appendingPathComponent("out", isDirectory: true)
        let tmp = work.appendingPathComponent("tmp", isDirectory: true)
        for dir in [work, out, tmp] { try SiteFiles.makePrivateDirectory(dir) }
        defer { NetscapeCookieWriter.remove(in: work) }
        // Never a browser session for a page on another site.
        let cookieFile = page.site == .web ? nil
            : try cookies.map { try NetscapeCookieWriter.write(cookieHeader: $0, site: page.site, in: work) }

        var runOptions = await options()
        runOptions.limitRateBytesPerSecond = Self.effectiveLimit(global: runOptions.limitRateBytesPerSecond, item: item.speedLimit)
        let args = try YtDlpArgumentBuilder.downloadArguments(
            pageURL: page.canonicalURL, selection: selection, workDirectory: work, toolchain: toolchain,
            cookieFile: cookieFile, userAgent: cookieFile != nil ? item.userAgent : nil, options: runOptions)
        NexusLog.siteMedia.info("download \(item.id.uuidString, privacy: .public) \(YtDlpArgumentBuilder.logSummary(hasCookies: cookieFile != nil, hasProxy: runOptions.proxyURL != nil, hasRateLimit: runOptions.limitRateBytesPerSecond != nil, mode: selection.mux?.rawValue ?? "none", engineVersion: toolchain.ytDlpVersion), privacy: .public)")

        // Two files when video and audio come separately (also playlist items: "bv+ba" chosen by -S).
        let separateAudio = selection.audioFormatID != nil || (selection.formatSort != nil && selection.audioOnly != true)
        let expected = selection.mux == .avfoundation || (selection.mux == .ffmpeg && separateAudio) ? 2 : 1
        let state = RunState(aggregator: SiteProgressAggregator(expectedFormats: expected,
                                                                estimatedTotal: selection.estimatedSizeBytes))
        let config = ChildProcessConfiguration(
            executable: toolchain.ytDlp, arguments: args, environment: toolchain.environment(temporaryDirectory: tmp),
            workingDirectory: work, timeout: nil, stdout: .lines, termination: termination)
        let result = try await ChildProcess.run(config, onStdoutLine: { line in
            guard let parsed = ProgressLineParser.parse(line) else { return }
            if let report = state.handle(parsed) { progress(report.done, report.total) }
        })
        guard result.exitCode == 0 else {
            throw StderrClassifier.classify(stderr: result.stderrText, exitCode: result.exitCode, site: page.site).error
        }
        let files = try Self.checkedFinalFiles(state.finalPaths, outDirectory: out)
        try await place(files, selection: selection, outputURL: outputURL)
        let size = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.int64Value
        if let size { progress(size, size) }
    }

    /// Every reported path must resolve inside `out/` and be a regular file. Duplicates are merged.
    static func checkedFinalFiles(_ paths: [String], outDirectory: URL) throws -> [URL] {
        var seen = Set<String>()
        var files: [URL] = []
        for path in paths {
            guard path.hasPrefix("/"), SiteFiles.isInside(path, directory: outDirectory.path),
                  let real = SiteFiles.realPath(path) else {
                throw NexusError.siteMedia(.outputRejected, StderrClassifier.message(for: .outputRejected, site: nil))
            }
            var st = stat()
            guard lstat(real, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
                throw NexusError.siteMedia(.outputRejected, StderrClassifier.message(for: .outputRejected, site: nil))
            }
            if seen.insert(real).inserted { files.append(URL(fileURLWithPath: real)) }
        }
        guard !files.isEmpty else {
            throw NexusError.siteMedia(.unknown, "The site engine finished without saving a file.")
        }
        return files
    }

    private func place(_ files: [URL], selection: MediaVariant, outputURL: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if selection.mux == .avfoundation, files.count >= 2 {
            guard let muxer else {
                throw NexusError.siteMedia(.needsFFmpeg, StderrClassifier.message(for: .needsFFmpeg, site: nil))
            }
            let video = files[0]
            let audio = files[1]
            do {
                try await muxer(video, audio, outputURL)
            } catch {
                if error is CancellationError { throw error }
                throw Self.keepSeparateTracks(video: video, audio: audio, outputURL: outputURL, reason: error)
            }
            try? fm.removeItem(at: video)
            try? fm.removeItem(at: audio)
            return
        }
        guard let file = files.last else { return }
        if fm.fileExists(atPath: outputURL.path) { try fm.removeItem(at: outputURL) }
        do {
            try fm.moveItem(at: file, to: outputURL)
        } catch {
            throw NexusError.fileSystem("Cannot save the downloaded video: \(error.localizedDescription)")
        }
    }

    /// Moves both tracks next to the output as `<name>.video.<ext>` / `<name>.audio.<ext>`.
    static func keepSeparateTracks(video: URL, audio: URL, outputURL: URL, reason: any Error) -> NexusError {
        let dir = outputURL.deletingLastPathComponent()
        let base = outputURL.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        func place(_ source: URL, suffix: String) -> String? {
            let wanted = FilenameSanitizer.sanitize("\(base).\(suffix).\(source.pathExtension)")
            let name = FilenameSanitizer.uniqueName(wanted) { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
            return (try? fm.moveItem(at: source, to: dir.appendingPathComponent(name))) != nil ? name : nil
        }
        let why = (reason as? NexusError)?.errorDescription ?? reason.localizedDescription
        guard let v = place(video, suffix: "video"), let a = place(audio, suffix: "audio") else {
            return .fileSystem("Combining video and audio failed (\(why)) and the separate tracks could not be saved.")
        }
        return .unsupported("Combining video and audio failed (\(why)). The separate tracks were saved as “\(v)” and “\(a)” in \(dir.path).")
    }
}

/// Progress and final paths of one run (filled from the stdout reader's queue).
private final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var aggregator: SiteProgressAggregator
    private var paths: [String] = []

    init(aggregator: SiteProgressAggregator) {
        self.aggregator = aggregator
    }

    func handle(_ line: SiteEngineLine) -> (done: Int64, total: Int64?)? {
        lock.lock()
        defer { lock.unlock() }
        switch line {
        case .progress(let p):
            aggregator.update(p)
            return (aggregator.done, aggregator.total)
        case .postprocess:
            return nil
        case .finalPath(let path):
            paths.append(path)
            return nil
        }
    }

    var finalPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }
}
