import Foundation
import NexusCore

/// JavaScript runtime handed to yt-dlp (`--js-runtimes`).
public enum SiteJSRuntime: Sendable, Hashable {
    case deno(URL)
    case node(URL)
}

/// Everything needed to run the site engine once: the verified executables and the private
/// runtime folders the children use as HOME and cache.
public struct SiteToolchain: Sendable, Hashable {
    /// yt-dlp executable (absolute, symlinks resolved).
    public var ytDlp: URL
    public var ytDlpVersion: String
    public var channel: SiteEngineChannel?
    public var jsRuntime: SiteJSRuntime?
    /// Folder holding `ffmpeg` and `ffprobe`, or nil when ffmpeg is not available.
    public var ffmpegDirectory: URL?
    /// `ToolsRuntime` root (HOME, XDG and cache folders are created inside).
    public var runtimeDirectory: URL
    /// Put ``ffmpegDirectory`` on the child's PATH (only for the Nexus-managed folder; a Homebrew
    /// folder holds many other programs, so it is passed with `--ffmpeg-location` only).
    public var ffmpegOnPath: Bool = true

    public init(ytDlp: URL, ytDlpVersion: String, channel: SiteEngineChannel? = nil, jsRuntime: SiteJSRuntime? = nil,
                ffmpegDirectory: URL? = nil, runtimeDirectory: URL) {
        self.ytDlp = ytDlp
        self.ytDlpVersion = ytDlpVersion
        self.channel = channel
        self.jsRuntime = jsRuntime
        self.ffmpegDirectory = ffmpegDirectory
        self.runtimeDirectory = runtimeDirectory
    }

    public var hasFFmpeg: Bool { ffmpegDirectory != nil }

    public var homeDirectory: URL { runtimeDirectory.appendingPathComponent("home", isDirectory: true) }
    public var configDirectory: URL { homeDirectory.appendingPathComponent(".config", isDirectory: true) }
    public var cacheDirectory: URL { runtimeDirectory.appendingPathComponent("cache", isDirectory: true) }
    /// `--cache-dir` for yt-dlp.
    public var ytDlpCacheDirectory: URL { cacheDirectory.appendingPathComponent("yt-dlp", isDirectory: true) }

    /// Creates the private runtime folders (0700).
    public func prepareRuntimeDirectories() throws {
        for dir in [runtimeDirectory, homeDirectory, configDirectory, cacheDirectory, ytDlpCacheDirectory] {
            try SiteFiles.makePrivateDirectory(dir)
        }
    }

    /// The complete child environment (nothing inherited from Nexus): PATH limited to the
    /// managed ffmpeg folder and the system folders, a private HOME/XDG/cache, TMPDIR inside the
    /// job's work folder, plugins disabled, UTF-8 output.
    public func environment(temporaryDirectory: URL) -> [String: String] {
        var path = "/usr/bin:/bin"
        if let ffmpegDirectory, ffmpegOnPath { path = ffmpegDirectory.path + ":" + path }
        return [
            "PATH": path,
            "HOME": homeDirectory.path,
            "XDG_CONFIG_HOME": configDirectory.path,
            "XDG_CACHE_HOME": cacheDirectory.path,
            "TMPDIR": temporaryDirectory.path,
            "YTDLP_NO_PLUGINS": "1",
            "PYTHONIOENCODING": "utf-8",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
        ]
    }
}

/// Supplies the toolchain for each engine run (the installer re-checks integrity once per session).
public protocol SiteToolchainProviding: Sendable {
    func toolchain() async throws -> SiteToolchain
}

/// Updates the engine after a "site changed" failure (newest stable, then nightly once).
public protocol SiteEngineUpdating: Sendable {
    /// Returns true when a different engine version is now active (worth one retry).
    func refreshEngineAfterSiteChange() async -> Bool
}

/// Small file helpers shared by the site engine.
enum SiteFiles {
    /// Creates a directory owned by the user with mode 0700 (also tightens an existing one).
    static func makePrivateDirectory(_ url: URL) throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            throw NexusError.fileSystem("Cannot create \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// `realpath(3)`, or nil when the path does not exist.
    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// True when `path` (resolved) is strictly inside `directory` (resolved).
    static func isInside(_ path: String, directory: String) -> Bool {
        guard let real = realPath(path), let base = realPath(directory) else { return false }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return real.hasPrefix(prefix) && real.count > prefix.count
    }
}
