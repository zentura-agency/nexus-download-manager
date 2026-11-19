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

    public let homeDirectory: URL
    public let hostExecutableURL: URL
    /// Finds installed browser apps; a browser counts as present when its app is installed or
    /// its user-data directory exists.
    public let locateApplication: ApplicationLocator

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser, hostExecutableURL: URL,
                locateApplication: @escaping ApplicationLocator = { _ in nil }) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.hostExecutableURL = hostExecutableURL.standardizedFileURL
        self.locateApplication = locateApplication
    }

    public var applicationSupport: URL {
        homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    private var manifestFileName: String { "\(Self.hostName).json" }

    /// Manifest locations that ``install(for:)`` would write right now.
    public func manifestURLs(for browser: BrowserKind) -> [URL] {
        let fm = FileManager.default
        switch browser {
        case .chrome, .firefox:
            let family: BrowserFamily = browser == .chrome ? .chromium : .firefox
            var urls: [URL] = []
            for entry in BrowserCatalog.entries(in: family) {
                guard let dir = entry.hostManifestDirectory(applicationSupport: applicationSupport),
                      let dataDirectory = entry.dataDirectory else { continue }
                let dataDir = applicationSupport.appendingPathComponent(dataDirectory, isDirectory: true)
                // Google Chrome and Firefox always get a manifest (their extensions are the
                // primary targets); other browsers only when installed or already used.
                let primary = entry.bundleID == "com.google.Chrome" || entry.bundleID == "org.mozilla.firefox"
                guard primary || fm.fileExists(atPath: dataDir.path) || locateApplication(entry.bundleID) != nil else { continue }
                let url = dir.appendingPathComponent(manifestFileName)
                if !urls.contains(url) { urls.append(url) }
            }
            // Discovered (unlisted) Chromium profiles are only written by an explicit Set Up
            // (``installDiscovered(relativePath:)``), never automatically.
            return urls
        case .safari:
            return []
        }
    }

    /// Every location a manifest may have been written to (used by uninstall).
    private func allManifestURLs(for browser: BrowserKind) -> [URL] {
        switch browser {
        case .chrome, .firefox:
            let family: BrowserFamily = browser == .chrome ? .chromium : .firefox
            var urls: [URL] = []
            for entry in BrowserCatalog.entries(in: family) {
                guard let dir = entry.hostManifestDirectory(applicationSupport: applicationSupport) else { continue }
                let url = dir.appendingPathComponent(manifestFileName)
                if !urls.contains(url) { urls.append(url) }
            }
            if browser == .chrome {
                for found in discoveredChromiumBrowsers() {
                    urls.append(applicationSupport.appendingPathComponent(found.relativePath, isDirectory: true)
                        .appendingPathComponent("NativeMessagingHosts/\(manifestFileName)"))
                }
            }
            return urls
        case .safari:
            return []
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

    /// Chromium-based browsers found by profile layout that are not in the catalog.
    public func discoveredChromiumBrowsers() -> [ChromiumProfileScanner.Found] {
        let known = Set(BrowserCatalog.entries.compactMap(\.dataDirectory))
        return ChromiumProfileScanner.scan(applicationSupport: applicationSupport, excluding: known)
    }

    /// Writes the manifest into one discovered Chromium user-data directory.
    @discardableResult
    public func installDiscovered(relativePath: String) throws -> URL {
        let dir = applicationSupport.appendingPathComponent(relativePath, isDirectory: true)
        try PathSafety.ensure(dir, isWithin: applicationSupport)
        guard ChromiumProfileScanner.isChromiumUserData(dir) else {
            throw NexusError.notFound("no Chromium profile at \(relativePath)")
        }
        let manifest = try manifest(for: .chrome)
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let url = dir.appendingPathComponent("NativeMessagingHosts", isDirectory: true).appendingPathComponent(manifestFileName)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if PathSafety.isSymlink(url) { try FileManager.default.removeItem(at: url) }
            try data.write(to: url, options: .atomic)
        } catch {
            throw NexusError.fileSystem("cannot write \(url.lastPathComponent): \(error.localizedDescription)")
        }
        return url
    }

    public func isDiscoveredInstalled(relativePath: String) -> Bool {
        isValidManifest(at: applicationSupport.appendingPathComponent(relativePath, isDirectory: true)
            .appendingPathComponent("NativeMessagingHosts/\(manifestFileName)"))
    }

    /// True when a manifest at `url` names our host and points at this installer's executable.
    public func isValidManifest(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = object["path"] as? String, let name = object["name"] as? String else { return false }
        return name == Self.hostName && path == hostExecutableURL.path
    }

    /// Host-registration status of one catalog browser.
    public func isInstalled(entry: BrowserCatalogEntry) -> Bool {
        guard let dir = entry.hostManifestDirectory(applicationSupport: applicationSupport) else { return false }
        return isValidManifest(at: dir.appendingPathComponent(manifestFileName))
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
