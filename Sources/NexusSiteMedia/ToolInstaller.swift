import Darwin
import Foundation
import NexusCore

/// What the yt-dlp install check learned.
public struct YtDlpSmokeReport: Sendable, Hashable {
    /// `--list-impersonate-targets` lists curl_cffi targets.
    public var hasImpersonation: Bool

    public init(hasImpersonation: Bool) {
        self.hasImpersonation = hasImpersonation
    }
}

/// Steps of an install that tests replace.
public struct ToolInstallerHooks: Sendable {
    /// Throws unless the executable contains an arm64 slice.
    public var architectureCheck: @Sendable (URL) throws -> Void
    /// Runs the staged yt-dlp: `--version` must equal the tag and `--help` must list every flag
    /// Nexus passes.
    public var ytDlpSmokeTest: @Sendable (_ executable: URL, _ tag: String, _ toolchain: SiteToolchain) async throws -> YtDlpSmokeReport
    /// Validates a code signature (optionally against a requirement); returns the Team ID.
    public var codeSignatureCheck: @Sendable (_ executable: URL, _ requirement: String?) throws -> String?

    public init(architectureCheck: @escaping @Sendable (URL) throws -> Void,
                ytDlpSmokeTest: @escaping @Sendable (URL, String, SiteToolchain) async throws -> YtDlpSmokeReport,
                codeSignatureCheck: @escaping @Sendable (URL, String?) throws -> String?) {
        self.architectureCheck = architectureCheck
        self.ytDlpSmokeTest = ytDlpSmokeTest
        self.codeSignatureCheck = codeSignatureCheck
    }

    public static let standard = ToolInstallerHooks(
        architectureCheck: { url in
            guard ToolVerifier.containsARM64(url) else {
                throw NexusError.siteMedia(.engineMissing, "\(url.lastPathComponent) isn't built for Apple silicon.")
            }
        },
        ytDlpSmokeTest: { exe, tag, toolchain in try await ToolInstaller.standardSmokeTest(exe, tag: tag, toolchain: toolchain) },
        codeSignatureCheck: { url, requirement in try ToolVerifier.checkCodeSignature(url, requirement: requirement) })
}

/// Result of an install or update.
public enum ToolInstallOutcome: Sendable, Hashable {
    case installed(version: String)
    case alreadyCurrent(version: String)
}

/// Downloads, verifies, installs, updates and rolls back the site tools under `<root>/Tools`.
///
/// yt-dlp (onedir `yt-dlp_macos.zip`, stable or nightly): the GitHub release must be
/// `immutable`; the archive's SHA-256 must equal the API `digest` **and** the `SHA2-256SUMS` line.
/// Deno (`deno-aarch64-apple-darwin.zip`): SHA-256 equals the API digest (and the `.sha256sum`
/// file when present) and the code signature is Deno Land's Developer ID. ffmpeg/ffprobe
/// (martin-riedl.de): SHA-256 equals the published `.sha256`, a valid signature, and the same Team
/// ID as the first install.
///
/// Archives are listed and vetted before `/usr/bin/ditto` extracts them into a private staging
/// folder (zip-slip and symlink checks before and after), executables must contain arm64, quarantine
/// attributes are removed, yt-dlp is smoke-tested with the hardened argv, `state.json` is written,
/// and the `current` symlink is swapped atomically (rename of a temporary link). The previous
/// version is kept for rollback; older ones are deleted. Downloads use their own ephemeral
/// URLSession, never the download engine. Once per session, before the first run, the active
/// executables are re-hashed against `state.json`; a mismatch sets the tool aside.
public actor ToolInstaller: SiteToolStatusProviding, SiteToolchainProviding, SiteEngineUpdating {
    public static let ytDlpAsset = "yt-dlp_macos.zip"
    public static let ytDlpSums = "SHA2-256SUMS"
    public static let ytDlpExecutable = "yt-dlp_macos"
    public static let denoAsset = "deno-aarch64-apple-darwin.zip"
    public static let denoRequirement = "anchor apple generic and certificate leaf[subject.OU] = \"2H4KBF436B\""
    static let maxArchiveBytes: Int64 = 400 << 20

    private let toolsRoot: URL
    private let runtimeRoot: URL
    private let policy: ToolSourcePolicy
    private let fetcher: any ToolFetching
    private let hooks: ToolInstallerHooks
    private let settings: @Sendable () async -> SiteVideoSettings
    private var integrityChecked = false
    private var lastEngineRefresh: Date?
    /// The tool operation in progress (install, update, roll back, remove, engine refresh). The
    /// next one waits for it: two operations changing the same tool folder at once would delete
    /// each other's staging folder (the pop-up's install and Settings' Install, for example).
    private var lastOperation: Task<Void, Never>?

    public init(paths: AppPaths, policy: ToolSourcePolicy = .production, fetcher: (any ToolFetching)? = nil,
                hooks: ToolInstallerHooks = .standard,
                settings: @escaping @Sendable () async -> SiteVideoSettings = { SiteVideoSettings() }) {
        toolsRoot = paths.toolsDirectory
        runtimeRoot = paths.toolsRuntimeDirectory
        self.policy = policy
        self.fetcher = fetcher ?? URLSessionToolFetcher(policy: policy)
        self.hooks = hooks
        self.settings = settings
    }

    // MARK: Paths and state

    func toolDirectory(_ tool: SiteTool) -> URL { toolsRoot.appendingPathComponent(tool.rawValue, isDirectory: true) }
    var stateURL: URL { toolsRoot.appendingPathComponent("state.json") }

    func loadState() -> ToolsState {
        guard let data = try? Data(contentsOf: stateURL) else { return ToolsState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ToolsState.self, from: data)) ?? ToolsState()
    }

    func saveState(_ state: ToolsState) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        let temp = toolsRoot.appendingPathComponent(".state-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw NexusError.fileSystem("Cannot write the site tools state")
        }
        guard rename(temp.path, stateURL.path) == 0 else {
            unlink(temp.path)
            throw NexusError.fileSystem("Cannot write the site tools state")
        }
    }

    /// Version folder names: plain tags only.
    static func isSafeVersion(_ v: String) -> Bool {
        !v.isEmpty && v.utf8.count <= 64 && v != "." && v != ".." && v != "current" && !v.hasPrefix(".")
            && v.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }

    /// Creates `Tools` and the tool folder (0700) and refuses folders another user owns or others can write.
    func prepareToolDirectory(_ tool: SiteTool) throws -> URL {
        try SiteFiles.makePrivateDirectory(toolsRoot)
        let dir = toolDirectory(tool)
        try SiteFiles.makePrivateDirectory(dir)
        for url in [toolsRoot, dir] { try Self.checkOwnership(url) }
        return dir
    }

    static func checkOwnership(_ url: URL) throws {
        var st = stat()
        guard lstat(url.path, &st) == 0, st.st_uid == getuid(), st.st_mode & 0o022 == 0 else {
            throw NexusError.siteMedia(.engineMissing, "The site tools folder has unsafe permissions.")
        }
    }

    // MARK: SiteToolStatusProviding

    public func toolsStatus() async -> SiteToolsStatus {
        let state = loadState()
        let prefs = await settings()
        var managed = Set(SiteTool.allCases)
        if !prefs.customYtDlpPath.isEmpty { managed.remove(.ytDlp) }
        if prefs.jsRuntime != .managedDeno { managed.remove(.deno) }
        if prefs.ffmpegSource != .managed { managed.remove(.ffmpeg) }
        var statuses: [SiteToolStatus] = []
        for tool in SiteTool.allCases {
            let record = state[tool]
            var status = SiteToolStatus(tool: tool, isInstalled: record.current != nil, version: record.current?.version,
                                        channel: record.current?.channel, installedAt: record.current?.installedAt,
                                        source: record.current != nil ? "Nexus" : nil, problem: record.problem)
            switch tool {
            case .ytDlp where !prefs.customYtDlpPath.isEmpty:
                status.isInstalled = FileManager.default.isExecutableFile(atPath: prefs.customYtDlpPath)
                status.source = "Custom path"
                status.version = status.isInstalled ? "custom" : nil
            case .deno:
                if case .systemNode(let path) = prefs.jsRuntime {
                    status.isInstalled = FileManager.default.isExecutableFile(atPath: path)
                    status.source = "Node.js"
                } else if case .none = prefs.jsRuntime {
                    status.isInstalled = false
                }
            case .ffmpeg:
                if prefs.ffmpegSource == .homebrew {
                    status.isInstalled = Self.homebrewFFmpeg() != nil
                    status.source = "Homebrew"
                } else if prefs.ffmpegSource == .none {
                    status.isInstalled = false
                }
            default: break
            }
            statuses.append(status)
        }
        return SiteToolsStatus(tools: statuses, managed: managed)
    }

    /// Runs `work` after the operation already in progress, if any. Cancelling the caller
    /// (closing the pop-up) cancels its own operation only.
    private func serialized<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = lastOperation
        let task = Task<T, any Error> {
            await previous?.value
            try Task.checkCancellation()
            return try await work()
        }
        lastOperation = Task { _ = try? await task.value }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    public func install(_ tools: Set<SiteTool>) async throws {
        try await serialized { [self] in
            let prefs = await settings()
            if tools.contains(.ytDlp) { _ = try await installYtDlp(channel: prefs.channel) }
            if tools.contains(.deno) { _ = try await installDeno() }
            if tools.contains(.ffmpeg) { _ = try await installFFmpeg() }
        }
    }

    public func checkForUpdates() async throws -> Bool {
        try await serialized { [self] in try await updateInstalledTools() }
    }

    private func updateInstalledTools() async throws -> Bool {
        let state = loadState()
        let prefs = await settings()
        var changed = false
        if let current = state[.ytDlp].current {
            if case .installed = try await installYtDlp(channel: current.channel ?? prefs.channel) { changed = true }
        }
        if state[.deno].current != nil, case .installed = try await installDeno() { changed = true }
        if state[.ffmpeg].current != nil, case .installed = try await installFFmpeg() { changed = true }
        return changed
    }

    public func rollback(_ tool: SiteTool) async throws {
        try await serialized { [self] in try await rollBack(tool) }
    }

    private func rollBack(_ tool: SiteTool) async throws {
        var state = loadState()
        var record = state[tool]
        guard let previous = record.previous else {
            throw NexusError.siteMedia(.engineMissing, "There is no earlier \(tool.displayName) to go back to.")
        }
        let dir = try prepareToolDirectory(tool)
        let versionDir = dir.appendingPathComponent(previous.version, isDirectory: true)
        for (path, expected) in previous.executables {
            guard (try? ToolVerifier.sha256(of: versionDir.appendingPathComponent(path))) == expected else {
                throw NexusError.siteMedia(.engineMissing, "The earlier \(tool.displayName) failed its safety check.")
            }
        }
        record.previous = record.current
        record.current = previous
        record.problem = nil
        state[tool] = record
        try saveState(state)
        try swapCurrentLink(in: dir, to: previous.version)
        integrityChecked = false
    }

    public func remove(_ tool: SiteTool) async throws {
        try await serialized { [self] in try await removeTool(tool) }
    }

    private func removeTool(_ tool: SiteTool) throws {
        var state = loadState()
        try? FileManager.default.removeItem(at: toolDirectory(tool))
        state[tool] = ToolRecord()
        try saveState(state)
    }

    // MARK: SiteEngineUpdating

    public func refreshEngineAfterSiteChange() async -> Bool {
        (try? await serialized { [self] in await refreshEngine() }) ?? false
    }

    private func refreshEngine() async -> Bool {
        let prefs = await settings()
        guard prefs.autoUpdate, prefs.customYtDlpPath.isEmpty, loadState()[.ytDlp].current != nil else { return false }
        if let last = lastEngineRefresh, Date().timeIntervalSince(last) < 600 { return false }
        lastEngineRefresh = Date()
        do {
            if case .installed = try await installYtDlp(channel: .stable) { return true }
            if prefs.autoEscalateToNightly, loadState()[.ytDlp].current?.channel != .nightly,
               case .installed = try await installYtDlp(channel: .nightly) {
                return true
            }
        } catch {
            NexusLog.siteMedia.error("engine refresh failed: \(error.localizedDescription, privacy: .public)")
        }
        return false
    }

    // MARK: yt-dlp

    public func installYtDlp(channel: SiteEngineChannel) async throws -> ToolInstallOutcome {
        let repo = channel == .nightly ? "yt-dlp/yt-dlp-nightly-builds" : "yt-dlp/yt-dlp"
        let release = try await latestRelease(repo)
        guard release.immutable == true else {
            throw NexusError.siteMedia(.engineMissing, "The yt-dlp release isn't marked immutable; it was not installed.")
        }
        guard Self.isSafeVersion(release.tagName) else {
            throw NexusError.siteMedia(.engineMissing, "The yt-dlp release has an unexpected version name.")
        }
        guard let zip = release.asset(named: Self.ytDlpAsset), let sums = release.asset(named: Self.ytDlpSums),
              let apiDigest = ToolVerifier.digestFromAPI(zip.digest) else {
            throw NexusError.siteMedia(.engineMissing, "The yt-dlp release is missing its files or checksums.")
        }
        let state = loadState()
        if let current = state[.ytDlp].current, current.version == release.tagName, current.channel == channel,
           current.archiveSHA256 == apiDigest {
            return .alreadyCurrent(version: current.version)
        }
        let sumsURL = try url(sums.browserDownloadURL)
        let sumsText = String(decoding: try await fetcher.data(from: sumsURL, maxBytes: 1 << 20), as: UTF8.self)
        guard let sumsDigest = ToolVerifier.digestFromSums(sumsText, fileName: Self.ytDlpAsset) else {
            throw NexusError.siteMedia(.engineMissing, "SHA2-256SUMS has no line for \(Self.ytDlpAsset).")
        }
        let runtimeRoot = self.runtimeRoot
        let hooks = self.hooks
        let installed = try await installArchives(
            tool: .ytDlp, version: release.tagName, channel: channel,
            archives: [(try url(zip.browserDownloadURL), [apiDigest, sumsDigest])],
            locate: { root in [try Self.locateExecutable(named: Self.ytDlpExecutable, in: root)] },
            verify: { root, executables in
                let exe = root.appendingPathComponent(executables[0])
                let toolchain = SiteToolchain(ytDlp: exe, ytDlpVersion: release.tagName, runtimeDirectory: runtimeRoot)
                try toolchain.prepareRuntimeDirectories()
                let report = try await hooks.ytDlpSmokeTest(exe, release.tagName, toolchain)
                if !report.hasImpersonation {
                    NexusLog.siteMedia.warning("yt-dlp lists no curl_cffi targets; some sites may fail")
                }
                return report.hasImpersonation
            })
        return .installed(version: installed.version)
    }

    /// The standard install-time check of a staged yt-dlp (hardened argv, private environment).
    static func standardSmokeTest(_ exe: URL, tag: String, toolchain: SiteToolchain) async throws -> YtDlpSmokeReport {
        let tmp = toolchain.runtimeDirectory.appendingPathComponent("tmp", isDirectory: true)
        try SiteFiles.makePrivateDirectory(tmp)
        func run(_ query: String) async throws -> String {
            let config = ChildProcessConfiguration(
                executable: exe, arguments: YtDlpArgumentBuilder.capabilityArguments(query),
                environment: toolchain.environment(temporaryDirectory: tmp), workingDirectory: toolchain.homeDirectory,
                timeout: 120, stdout: .capture(maxBytes: 4 << 20))
            let result = try await ChildProcess.run(config)
            guard result.exitCode == 0, !result.timedOut, !result.stdoutOverflow else {
                throw NexusError.siteMedia(.engineMissing, "The downloaded yt-dlp didn't run correctly (\(query)).")
            }
            return String(decoding: result.stdout, as: UTF8.self)
        }
        let version = try await run("--version").trimmingCharacters(in: .whitespacesAndNewlines)
        guard version == tag else {
            throw NexusError.siteMedia(.engineMissing, "The downloaded yt-dlp reports version \(version.prefix(40)), expected \(tag).")
        }
        let help = try await run("--help")
        let missing = YtDlpArgumentBuilder.requiredHelpFlags.filter { flag in
            !help.contains(flag + " ") && !help.contains(flag + "\n") && !help.contains(flag + ",") && !help.contains(flag + "=")
        }
        guard missing.isEmpty else {
            throw NexusError.siteMedia(.engineMissing, "The downloaded yt-dlp lacks options Nexus needs (\(missing.prefix(3).joined(separator: ", "))).")
        }
        let targets = (try? await run("--list-impersonate-targets")) ?? ""
        return YtDlpSmokeReport(hasImpersonation: targets.lowercased().contains("curl_cffi"))
    }

    // MARK: Deno

    public func installDeno() async throws -> ToolInstallOutcome {
        let release = try await latestRelease("denoland/deno")
        guard Self.isSafeVersion(release.tagName), Self.isSupportedDeno(release.tagName) else {
            throw NexusError.siteMedia(.engineMissing, "The Deno release has an unsupported version.")
        }
        guard let zip = release.asset(named: Self.denoAsset), let apiDigest = ToolVerifier.digestFromAPI(zip.digest) else {
            throw NexusError.siteMedia(.engineMissing, "The Deno release is missing its files or checksums.")
        }
        if let current = loadState()[.deno].current, current.version == release.tagName, current.archiveSHA256 == apiDigest {
            return .alreadyCurrent(version: current.version)
        }
        var digests = [apiDigest]
        if let sums = release.asset(named: Self.denoAsset + ".sha256sum") {
            let text = String(decoding: try await fetcher.data(from: try url(sums.browserDownloadURL), maxBytes: 64 << 10), as: UTF8.self)
            guard let digest = ToolVerifier.digestFromChecksumFile(text) else {
                throw NexusError.siteMedia(.engineMissing, "The Deno checksum file is unreadable.")
            }
            digests.append(digest)
        }
        let hooks = self.hooks
        let installed = try await installArchives(
            tool: .deno, version: release.tagName, channel: nil,
            archives: [(try url(zip.browserDownloadURL), digests)],
            locate: { root in [try Self.locateExecutable(named: "deno", in: root)] },
            verify: { root, executables in
                _ = try hooks.codeSignatureCheck(root.appendingPathComponent(executables[0]), Self.denoRequirement)
                return nil
            })
        return .installed(version: installed.version)
    }

    /// Deno 2.3 or newer.
    static func isSupportedDeno(_ tag: String) -> Bool {
        let numbers = tag.drop(while: { $0 == "v" }).split(separator: ".").compactMap { Int($0) }
        guard numbers.count >= 2 else { return false }
        return numbers[0] > 2 || (numbers[0] == 2 && numbers[1] >= 3)
    }

    // MARK: ffmpeg

    public func installFFmpeg() async throws -> ToolInstallOutcome {
        let base = policy.ffmpegBaseURL.appendingPathComponent("redirect/latest/macos/arm64/release")
        var archives: [(URL, [String])] = []
        var builds = Set<String>()
        for name in ["ffmpeg", "ffprobe"] {
            // The "latest" link redirects to one build (…/download/macos/arm64/<build>/<name>.zip); the
            // checksum only exists next to that file. Pin the build first so file and checksum match.
            let zipURL = try await fetcher.finalURL(for: base.appendingPathComponent("\(name).zip"))
            guard zipURL.lastPathComponent == "\(name).zip" else {
                throw NexusError.siteMedia(.engineMissing, "The \(name) download address looks wrong.")
            }
            builds.insert(zipURL.deletingLastPathComponent().path)
            guard let shaURL = URL(string: zipURL.absoluteString + ".sha256") else {
                throw NexusError.siteMedia(.engineMissing, "The \(name) checksum address looks wrong.")
            }
            let text = String(decoding: try await fetcher.data(from: shaURL, maxBytes: 64 << 10), as: UTF8.self)
            guard let digest = ToolVerifier.digestFromChecksumFile(text) else {
                throw NexusError.siteMedia(.engineMissing, "The \(name) checksum file is unreadable.")
            }
            archives.append((zipURL, [digest]))
        }
        guard builds.count == 1 else {
            throw NexusError.siteMedia(.engineMissing, "ffmpeg and ffprobe came from different builds; try again in a moment.")
        }
        let version = "sha-" + archives[0].1[0].prefix(12)
        let state = loadState()
        if let current = state[.ffmpeg].current, current.archiveSHA256 == archives[0].1[0] {
            return .alreadyCurrent(version: current.version)
        }
        let hooks = self.hooks
        let knownTeam = state[.ffmpeg].teamID
        let installed = try await installArchives(
            tool: .ffmpeg, version: version, channel: nil, archives: archives,
            locate: { root in
                [try Self.locateExecutable(named: "ffmpeg", in: root), try Self.locateExecutable(named: "ffprobe", in: root)]
            },
            verify: { root, executables in
                var team: String?
                for exe in executables {
                    guard let id = try hooks.codeSignatureCheck(root.appendingPathComponent(exe), nil), !id.isEmpty else {
                        throw NexusError.siteMedia(.engineMissing, "The ffmpeg download isn't signed by a developer.")
                    }
                    if let team, team != id { throw NexusError.siteMedia(.engineMissing, "ffmpeg and ffprobe are signed by different developers.") }
                    team = id
                }
                if let knownTeam, knownTeam != team {
                    throw NexusError.siteMedia(.engineMissing, "The ffmpeg download is signed by a different developer than before.")
                }
                return team
            })
        return .installed(version: installed.version)
    }

    /// Homebrew's ffmpeg folder when both programs exist.
    static func homebrewFFmpeg() -> URL? {
        let dir = URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true)
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: dir.appendingPathComponent("ffmpeg").path),
              fm.isExecutableFile(atPath: dir.appendingPathComponent("ffprobe").path) else { return nil }
        return dir
    }

    // MARK: Shared install pipeline

    func latestRelease(_ repo: String) async throws -> GitHubRelease {
        let api = policy.apiBaseURL.appendingPathComponent("repos/\(repo)/releases/latest")
        // Conditional request: an unchanged release answers 304, which doesn't use up GitHub's
        // 60-requests-per-hour limit for this network (found in live testing). The cached answer is
        // only reused after GitHub itself said it is still current.
        let cacheFile = toolsRoot.appendingPathComponent(".release-\(repo.replacingOccurrences(of: "/", with: "_")).json")
        struct Cached: Codable { var etag: String; var body: Data }
        let cached = (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(Cached.self, from: $0) }
        let answer = try await fetcher.conditionalData(from: api, etag: cached?.etag, maxBytes: 4 << 20)
        let data: Data
        if let fresh = answer.data {
            data = fresh
            if let etag = answer.etag, !etag.isEmpty, let encoded = try? JSONEncoder().encode(Cached(etag: etag, body: fresh)) {
                try? encoded.write(to: cacheFile, options: .atomic)
            }
        } else if let cached {
            data = cached.body
        } else {
            throw NexusError.siteMedia(.engineMissing, "The release information couldn't be read.")
        }
        do {
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            guard release.draft != true else { throw NexusError.siteMedia(.engineMissing, "The release is a draft.") }
            return release
        } catch let error as NexusError {
            throw error
        } catch {
            throw NexusError.siteMedia(.engineMissing, "The release information couldn't be read.")
        }
    }

    private func url(_ string: String) throws -> URL {
        guard let url = URL(string: string) else {
            throw NexusError.siteMedia(.engineMissing, "A site tool download was refused (bad address).")
        }
        try policy.check(url)
        return url
    }

    static func locateExecutable(named name: String, in root: URL) throws -> String {
        let fm = FileManager.default
        var candidates = [name]
        let top = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        for entry in top where !entry.hasPrefix(".") && entry != "__MACOSX" {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: root.appendingPathComponent(entry).path, isDirectory: &isDir), isDir.boolValue {
                candidates.append(entry + "/" + name)
            }
        }
        for relative in candidates {
            var st = stat()
            let path = root.appendingPathComponent(relative).path
            if lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                if st.st_mode & 0o100 == 0 { _ = chmod(path, 0o755) }
                return relative
            }
        }
        throw NexusError.siteMedia(.engineMissing, "The download doesn't contain \(name).")
    }

    /// Downloads, verifies and activates one version. `verify` returns a Bool (yt-dlp
    /// impersonation) or a Team ID (ffmpeg) for the record.
    private func installArchives(
        tool: SiteTool, version: String, channel: SiteEngineChannel?, archives: [(URL, [String])],
        locate: @Sendable (URL) throws -> [String],
        verify: @Sendable (URL, [String]) async throws -> (any Sendable)?
    ) async throws -> InstalledToolVersion {
        guard Self.isSafeVersion(version) else { throw NexusError.siteMedia(.engineMissing, "Unexpected version name.") }
        let dir = try prepareToolDirectory(tool)
        let staging = dir.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try SiteFiles.makePrivateDirectory(staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        let extracted = staging.appendingPathComponent("x", isDirectory: true)
        try SiteFiles.makePrivateDirectory(extracted)

        var firstDigest = ""
        for (index, archive) in archives.enumerated() {
            let (source, expected) = archive
            let file = staging.appendingPathComponent("download-\(index).zip")
            try await fetcher.download(from: source, to: file, maxBytes: Self.maxArchiveBytes)
            let computed = try ToolVerifier.sha256(of: file)
            guard !expected.isEmpty, expected.allSatisfy({ $0.lowercased() == computed }) else {
                throw NexusError.siteMedia(.engineMissing, "The \(tool.displayName) download failed its checksum check.")
            }
            if index == 0 { firstDigest = computed }
            _ = try ToolVerifier.validatedEntries(ofZip: file)
            try await Self.extract(file, to: extracted)
            try? FileManager.default.removeItem(at: file)
        }
        try ToolVerifier.checkExtractedTree(extracted)

        let executables = try locate(extracted)
        for exe in executables { try hooks.architectureCheck(extracted.appendingPathComponent(exe)) }
        let extra = try await verify(extracted, executables)
        var hashes: [String: String] = [:]
        for exe in executables { hashes[exe] = try ToolVerifier.sha256(of: extracted.appendingPathComponent(exe)) }

        var state = loadState()
        var record = state[tool]
        let destination = dir.appendingPathComponent(version, isDirectory: true)
        if record.previous?.version == version { record.previous = nil }
        if record.current?.version == version { record.current = nil }
        try? FileManager.default.removeItem(at: destination)
        guard rename(extracted.path, destination.path) == 0 else {
            throw NexusError.fileSystem("Cannot activate \(tool.displayName): \(String(cString: strerror(errno)))")
        }
        let installed = InstalledToolVersion(
            version: version, channel: channel, archiveSHA256: firstDigest, executables: hashes,
            mainExecutable: executables[0], installedAt: Date(), sourceURL: archives[0].0.absoluteString,
            hasImpersonation: extra as? Bool)
        if let current = record.current { record.previous = current }
        record.current = installed
        record.problem = nil
        if record.teamID == nil, let team = extra as? String { record.teamID = team }
        state[tool] = record
        try saveState(state)
        try swapCurrentLink(in: dir, to: version)
        prune(dir, keep: [record.current?.version, record.previous?.version].compactMap { $0 })
        NexusLog.siteMedia.info("installed \(tool.rawValue, privacy: .public) \(version, privacy: .public)")
        return installed
    }

    /// `ditto -x -k` into `destination` (no resource forks, extended attributes or quarantine).
    static func extract(_ archive: URL, to destination: URL) async throws {
        let config = ChildProcessConfiguration(
            executable: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["-x", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", archive.path, destination.path],
            environment: ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"],
            workingDirectory: destination, timeout: 600, stdout: .capture(maxBytes: 1 << 20))
        let result = try await ChildProcess.run(config)
        guard result.exitCode == 0 else {
            throw NexusError.fileSystem("Cannot unpack the site tool download")
        }
    }

    /// Points `current` at `version` atomically (rename of a temporary symlink).
    func swapCurrentLink(in dir: URL, to version: String) throws {
        let temp = dir.appendingPathComponent(".current-\(UUID().uuidString)").path
        guard symlink(version, temp) == 0 else {
            throw NexusError.fileSystem("Cannot switch versions: \(String(cString: strerror(errno)))")
        }
        guard rename(temp, dir.appendingPathComponent("current").path) == 0 else {
            unlink(temp)
            throw NexusError.fileSystem("Cannot switch versions: \(String(cString: strerror(errno)))")
        }
    }

    private func prune(_ dir: URL, keep: [String]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in names where name != "current" && !keep.contains(name) && !name.hasPrefix(".bad-") {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    // MARK: Integrity and toolchain

    /// Re-hashes the active executables against `state.json` and checks folder permissions.
    /// A mismatching tool is renamed to `.bad-<time>` and must be reinstalled.
    public func verifyIntegrity() throws {
        var state = loadState()
        var ytDlpProblem: String?
        for tool in SiteTool.allCases {
            var record = state[tool]
            guard let current = record.current else { continue }
            let dir = toolDirectory(tool)
            let versionDir = dir.appendingPathComponent(current.version, isDirectory: true)
            var ok = (try? Self.checkOwnership(toolsRoot)) != nil && (try? Self.checkOwnership(dir)) != nil
            let link = try? FileManager.default.destinationOfSymbolicLink(atPath: dir.appendingPathComponent("current").path)
            ok = ok && link == current.version
            for (path, expected) in current.executables where ok {
                let file = versionDir.appendingPathComponent(path)
                var st = stat()
                ok = lstat(file.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG && st.st_mode & 0o022 == 0
                    && st.st_uid == getuid() && (try? ToolVerifier.sha256(of: file)) == expected
            }
            if ok { continue }
            let bad = dir.appendingPathComponent(".bad-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
            _ = rename(versionDir.path, bad.path)
            unlink(dir.appendingPathComponent("current").path)
            record.current = nil
            record.problem = "\(tool.displayName) failed its safety check and was set aside. Reinstall it."
            state[tool] = record
            if tool == .ytDlp { ytDlpProblem = record.problem }
            NexusLog.siteMedia.error("integrity check failed for \(tool.rawValue, privacy: .public)")
        }
        try saveState(state)
        integrityChecked = true
        if let ytDlpProblem { throw NexusError.siteMedia(.engineMissing, ytDlpProblem) }
    }

    public func toolchain() async throws -> SiteToolchain {
        let prefs = await settings()
        if !integrityChecked { try verifyIntegrity() }
        let state = loadState()
        let fm = FileManager.default

        var exe: URL
        var version: String
        var channel: SiteEngineChannel?
        if !prefs.customYtDlpPath.isEmpty {
            let path = (prefs.customYtDlpPath as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), fm.isExecutableFile(atPath: path), let real = SiteFiles.realPath(path) else {
                throw NexusError.siteMedia(.engineMissing, "The custom yt-dlp path isn't a program.")
            }
            exe = URL(fileURLWithPath: real)
            version = "custom"
        } else {
            guard let current = state[.ytDlp].current,
                  let real = SiteFiles.realPath(toolDirectory(.ytDlp).appendingPathComponent("current")
                      .appendingPathComponent(current.mainExecutable).path) else {
                throw NexusError.siteMedia(.engineMissing, StderrClassifier.message(for: .engineMissing, site: nil))
            }
            exe = URL(fileURLWithPath: real)
            version = current.version
            channel = current.channel
        }

        var js: SiteJSRuntime?
        switch prefs.jsRuntime {
        case .managedDeno:
            if let deno = state[.deno].current,
               let real = SiteFiles.realPath(toolDirectory(.deno).appendingPathComponent("current")
                   .appendingPathComponent(deno.mainExecutable).path) {
                js = .deno(URL(fileURLWithPath: real))
            }
        case .systemNode(let path):
            if path.hasPrefix("/"), fm.isExecutableFile(atPath: path), let real = SiteFiles.realPath(path) {
                js = .node(URL(fileURLWithPath: real))
            }
        case .none:
            js = nil
        }

        var ffmpeg: URL?
        var managedFFmpeg = false
        switch prefs.ffmpegSource {
        case .managed:
            if state[.ffmpeg].current != nil,
               let real = SiteFiles.realPath(toolDirectory(.ffmpeg).appendingPathComponent("current").path) {
                ffmpeg = URL(fileURLWithPath: real, isDirectory: true)
                managedFFmpeg = true
            }
        case .homebrew: ffmpeg = Self.homebrewFFmpeg()
        case .none: ffmpeg = nil
        }
        var toolchain = SiteToolchain(ytDlp: exe, ytDlpVersion: version, channel: channel, jsRuntime: js,
                                      ffmpegDirectory: ffmpeg, runtimeDirectory: runtimeRoot)
        toolchain.ffmpegOnPath = managedFFmpeg
        return toolchain
    }
}
