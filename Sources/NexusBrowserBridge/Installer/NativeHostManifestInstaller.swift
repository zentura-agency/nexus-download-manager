import Foundation
import NexusCore

/// Writes and removes native messaging host manifests for Chromium-family browsers and Firefox.
///
/// - Chrome: `<home>/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.nexusdm.native_host.json`
///   (always), plus Chromium, Brave and Microsoft Edge equivalents when that browser's data
///   directory already exists. `allowed_origins` = `["chrome-extension://<ID>/"]`.
/// - Firefox: `<home>/Library/Application Support/Mozilla/NativeMessagingHosts/com.nexusdm.native_host.json`
///   with `allowed_extensions` = `["nexus-download-manager@nexusdm.app"]`.
/// - Safari has no manifest; it talks to the bundled Safari Web Extension.
///
/// `path` is the absolute path of `nexus-native-host` inside the installed app bundle
/// (`Contents/MacOS/nexus-native-host`). The home directory is injectable for tests.
public struct NativeHostManifestInstaller: Sendable {
    public static let hostName = AppPaths.nativeMessagingHostName
    public static let firefoxExtensionID = "nexus-download-manager@nexusdm.app"
    public static let chromeExtensionID = ChromeExtensionIdentity.extensionID
    public static let hostDescription = "Nexus Download Manager browser bridge"

    /// A Chromium-family browser data directory (relative to Application Support).
    struct ChromiumVariant: Sendable {
        var dataDirectory: String
        var alwaysInstall: Bool
    }

    static let chromiumVariants: [ChromiumVariant] = [
        ChromiumVariant(dataDirectory: "Google/Chrome", alwaysInstall: true),
        ChromiumVariant(dataDirectory: "Chromium", alwaysInstall: false),
        ChromiumVariant(dataDirectory: "BraveSoftware/Brave-Browser", alwaysInstall: false),
        ChromiumVariant(dataDirectory: "Microsoft Edge", alwaysInstall: false),
    ]

    public let homeDirectory: URL
    public let hostExecutableURL: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser, hostExecutableURL: URL) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.hostExecutableURL = hostExecutableURL.standardizedFileURL
    }

    private var applicationSupport: URL {
        homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    private var manifestFileName: String { "\(Self.hostName).json" }

    /// Manifest locations that ``install(for:)`` would write right now.
    public func manifestURLs(for browser: BrowserKind) -> [URL] {
        let fm = FileManager.default
        switch browser {
        case .chrome:
            return Self.chromiumVariants.compactMap { variant in
                let dataDir = applicationSupport.appendingPathComponent(variant.dataDirectory, isDirectory: true)
                guard variant.alwaysInstall || fm.fileExists(atPath: dataDir.path) else { return nil }
                return dataDir.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
                    .appendingPathComponent(manifestFileName)
            }
        case .firefox:
            return [applicationSupport.appendingPathComponent("Mozilla/NativeMessagingHosts", isDirectory: true)
                .appendingPathComponent(manifestFileName)]
        case .safari:
            return []
        }
    }

    /// Every location a manifest may have been written to (used by uninstall).
    private func allManifestURLs(for browser: BrowserKind) -> [URL] {
        switch browser {
        case .chrome:
            return Self.chromiumVariants.map {
                applicationSupport.appendingPathComponent($0.dataDirectory, isDirectory: true)
                    .appendingPathComponent("NativeMessagingHosts", isDirectory: true)
                    .appendingPathComponent(manifestFileName)
            }
        case .firefox, .safari:
            return manifestURLs(for: browser)
        }
    }

    /// The manifest JSON object for a browser.
    public func manifest(for browser: BrowserKind) throws -> [String: Any] {
        var json: [String: Any] = [
            "name": Self.hostName,
            "description": Self.hostDescription,
            "path": hostExecutableURL.path,
            "type": "stdio",
        ]
        switch browser {
        case .chrome: json["allowed_origins"] = [ChromeExtensionIdentity.origin]
        case .firefox: json["allowed_extensions"] = [Self.firefoxExtensionID]
        case .safari: throw NexusError.unsupported("Safari uses the bundled Safari Web Extension; no host manifest is needed")
        }
        return json
    }

    /// Writes the manifest(s). Returns the files written.
    @discardableResult
    public func install(for browser: BrowserKind) throws -> [URL] {
        guard hostExecutableURL.path.hasPrefix("/") else {
            throw NexusError.invalidArgument("native host path must be absolute")
        }
        let manifest = try manifest(for: browser)
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw NexusError.fileSystem("cannot encode host manifest: \(error.localizedDescription)")
        }
        if !FileManager.default.isExecutableFile(atPath: hostExecutableURL.path) {
            NexusLog.browser.notice("Native host executable is missing or not executable; writing manifest anyway")
        }
        let fm = FileManager.default
        var written: [URL] = []
        for url in manifestURLs(for: browser) {
            do {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if PathSafety.isSymlink(url) { try fm.removeItem(at: url) }
                try data.write(to: url, options: .atomic)
                try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
                written.append(url)
            } catch {
                throw NexusError.fileSystem("cannot write \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        NexusLog.browser.info("Installed native host manifest for \(browser.rawValue, privacy: .public) (\(written.count) location(s))")
        return written
    }

    /// Removes every manifest this installer may have written for `browser`.
    public func uninstall(for browser: BrowserKind) throws {
        let fm = FileManager.default
        for url in allManifestURLs(for: browser) where fm.fileExists(atPath: url.path) || PathSafety.isSymlink(url) {
            do { try fm.removeItem(at: url) } catch {
                throw NexusError.fileSystem("cannot remove \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        NexusLog.browser.info("Removed native host manifest for \(browser.rawValue, privacy: .public)")
    }

    /// True when a manifest exists for `browser` and points at this installer's host executable.
    public func isInstalled(for browser: BrowserKind) -> Bool {
        guard browser != .safari else { return false }
        return manifestURLs(for: browser).contains { url in
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let path = object["path"] as? String, let name = object["name"] as? String else { return false }
            return name == Self.hostName && path == hostExecutableURL.path
        }
    }
}
