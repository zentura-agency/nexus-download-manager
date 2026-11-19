import Foundation
import NexusCore

/// Browsers Nexus knows how to integrate with on macOS.
///
/// Chromium-family browsers all load the same Chrome extension (same fixed extension ID) and read
/// native messaging host manifests from `<their user-data directory>/NativeMessagingHosts`.
/// Firefox and its editions read `~/Library/Application Support/Mozilla/NativeMessagingHosts`;
/// LibreWolf uses its own directory. Safari uses the bundled Safari Web Extension.
public struct BrowserCatalogEntry: Sendable, Hashable {
    public var bundleID: String
    public var name: String
    public var family: BrowserFamily
    /// User-data directory relative to `~/Library/Application Support` (nil for Safari).
    public var dataDirectory: String?
    /// Extensions page to open for setup (nil when the browser has no such URL).
    public var extensionsPageURL: String?

    public init(bundleID: String, name: String, family: BrowserFamily, dataDirectory: String?, extensionsPageURL: String?) {
        self.bundleID = bundleID
        self.name = name
        self.family = family
        self.dataDirectory = dataDirectory
        self.extensionsPageURL = extensionsPageURL
    }

    /// Where this browser looks for native messaging host manifests.
    public func hostManifestDirectory(applicationSupport: URL) -> URL? {
        guard let dataDirectory else { return nil }
        return applicationSupport.appendingPathComponent(dataDirectory, isDirectory: true)
            .appendingPathComponent("NativeMessagingHosts", isDirectory: true)
    }
}

public enum BrowserCatalog {
    public static let firefoxDebuggingPage = "about:debugging#/runtime/this-firefox"

    public static let entries: [BrowserCatalogEntry] = [
        // Chromium family
        .init(bundleID: "com.google.Chrome", name: "Google Chrome", family: .chromium,
              dataDirectory: "Google/Chrome", extensionsPageURL: "chrome://extensions"),
        .init(bundleID: "com.google.Chrome.beta", name: "Google Chrome Beta", family: .chromium,
              dataDirectory: "Google/Chrome Beta", extensionsPageURL: "chrome://extensions"),
        .init(bundleID: "com.google.Chrome.dev", name: "Google Chrome Dev", family: .chromium,
              dataDirectory: "Google/Chrome Dev", extensionsPageURL: "chrome://extensions"),
        .init(bundleID: "com.google.Chrome.canary", name: "Google Chrome Canary", family: .chromium,
              dataDirectory: "Google/Chrome Canary", extensionsPageURL: "chrome://extensions"),
        .init(bundleID: "org.chromium.Chromium", name: "Chromium", family: .chromium,
              dataDirectory: "Chromium", extensionsPageURL: "chrome://extensions"),
        .init(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", family: .chromium,
              dataDirectory: "Microsoft Edge", extensionsPageURL: "edge://extensions"),
        .init(bundleID: "com.microsoft.edgemac.Beta", name: "Microsoft Edge Beta", family: .chromium,
              dataDirectory: "Microsoft Edge Beta", extensionsPageURL: "edge://extensions"),
        .init(bundleID: "com.microsoft.edgemac.Dev", name: "Microsoft Edge Dev", family: .chromium,
              dataDirectory: "Microsoft Edge Dev", extensionsPageURL: "edge://extensions"),
        .init(bundleID: "com.microsoft.edgemac.Canary", name: "Microsoft Edge Canary", family: .chromium,
              dataDirectory: "Microsoft Edge Canary", extensionsPageURL: "edge://extensions"),
        .init(bundleID: "com.brave.Browser", name: "Brave", family: .chromium,
              dataDirectory: "BraveSoftware/Brave-Browser", extensionsPageURL: "brave://extensions"),
        .init(bundleID: "com.brave.Browser.beta", name: "Brave Beta", family: .chromium,
              dataDirectory: "BraveSoftware/Brave-Browser-Beta", extensionsPageURL: "brave://extensions"),
        .init(bundleID: "com.brave.Browser.nightly", name: "Brave Nightly", family: .chromium,
              dataDirectory: "BraveSoftware/Brave-Browser-Nightly", extensionsPageURL: "brave://extensions"),
        .init(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", family: .chromium,
              dataDirectory: "Vivaldi", extensionsPageURL: "vivaldi://extensions"),
        .init(bundleID: "com.operasoftware.Opera", name: "Opera", family: .chromium,
              dataDirectory: "com.operasoftware.Opera", extensionsPageURL: "opera://extensions"),
        .init(bundleID: "com.operasoftware.OperaGX", name: "Opera GX", family: .chromium,
              dataDirectory: "com.operasoftware.OperaGX", extensionsPageURL: "opera://extensions"),
        .init(bundleID: "company.thebrowser.Browser", name: "Arc", family: .chromium,
              dataDirectory: "Arc/User Data", extensionsPageURL: "arc://extensions"),
        .init(bundleID: "com.vivaldi.Vivaldi.snapshot", name: "Vivaldi Snapshot", family: .chromium,
              dataDirectory: "Vivaldi Snapshot", extensionsPageURL: "vivaldi://extensions"),
        .init(bundleID: "com.operasoftware.OperaNext", name: "Opera Beta", family: .chromium,
              dataDirectory: "com.operasoftware.OperaNext", extensionsPageURL: "opera://extensions"),
        .init(bundleID: "com.operasoftware.OperaDeveloper", name: "Opera Developer", family: .chromium,
              dataDirectory: "com.operasoftware.OperaDeveloper", extensionsPageURL: "opera://extensions"),
        .init(bundleID: "ru.yandex.desktop.yandex-browser", name: "Yandex Browser", family: .chromium,
              dataDirectory: "Yandex/YandexBrowser", extensionsPageURL: "browser://extensions"),
        // Firefox family
        .init(bundleID: "org.mozilla.firefox", name: "Mozilla Firefox", family: .firefox,
              dataDirectory: "Mozilla", extensionsPageURL: firefoxDebuggingPage),
        .init(bundleID: "org.mozilla.firefoxdeveloperedition", name: "Firefox Developer Edition", family: .firefox,
              dataDirectory: "Mozilla", extensionsPageURL: firefoxDebuggingPage),
        .init(bundleID: "org.mozilla.nightly", name: "Firefox Nightly", family: .firefox,
              dataDirectory: "Mozilla", extensionsPageURL: firefoxDebuggingPage),
        .init(bundleID: "io.gitlab.librewolf-community", name: "LibreWolf", family: .firefox,
              dataDirectory: "LibreWolf", extensionsPageURL: firefoxDebuggingPage),
        // Safari
        .init(bundleID: "com.apple.Safari", name: "Safari", family: .safari,
              dataDirectory: nil, extensionsPageURL: nil),
    ]

    public static func entry(bundleID: String) -> BrowserCatalogEntry? {
        entries.first { $0.bundleID == bundleID }
    }

    public static func entries(in family: BrowserFamily) -> [BrowserCatalogEntry] {
        entries.filter { $0.family == family }
    }
}

/// Finds installed applications (injectable for tests).
public typealias ApplicationLocator = @Sendable (_ bundleID: String) -> URL?

/// Finds Chromium-based browsers that are not in ``BrowserCatalog`` by their profile layout.
///
/// A Chromium user-data directory contains a `Local State` file and a `Default/Preferences`
/// profile file. Electron apps (Slack, VS Code, …) also have `Local State` but keep their
/// preferences at the root without a `Default` profile, so they are not matched.
/// Directories are searched up to two levels below `~/Library/Application Support`
/// (e.g. `Vendor/Browser`, `Browser/User Data`).
public enum ChromiumProfileScanner {
    public struct Found: Sendable, Hashable {
        /// Path relative to Application Support (e.g. "Thorium" or "Vendor/Browser/User Data").
        public var relativePath: String
        public var displayName: String
    }

    public static func isChromiumUserData(_ dir: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent("Local State").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("Default/Preferences").path)
    }

    /// Searches up to three levels below Application Support (e.g. `Vendor/Product/User Data`).
    public static func scan(applicationSupport: URL, excluding known: Set<String>, maxDepth: Int = 3) -> [Found] {
        let fm = FileManager.default
        var result: [Found] = []
        func directories(in url: URL) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).filter { name in
                guard !name.hasPrefix(".") else { return false }
                let child = url.appendingPathComponent(name)
                var isDir: ObjCBool = false
                return fm.fileExists(atPath: child.path, isDirectory: &isDir) && isDir.boolValue && !PathSafety.isSymlink(child)
            }
        }
        func walk(_ components: [String]) {
            let dir = components.reduce(applicationSupport) { $0.appendingPathComponent($1, isDirectory: true) }
            if !components.isEmpty, isChromiumUserData(dir) {
                let rel = components.joined(separator: "/")
                if !known.contains(rel), components.first != AppPaths.appName {
                    let name = components.first { $0 != "User Data" } ?? rel
                    result.append(Found(relativePath: rel, displayName: name))
                }
                return // a profile root never contains another browser
            }
            guard components.count < maxDepth else { return }
            for name in directories(in: dir) { walk(components + [name]) }
        }
        walk([])
        return result.sorted { $0.relativePath < $1.relativePath }
    }

    /// Identifier used for discovered browsers in ``DetectedBrowser/id``.
    public static func identifier(for relativePath: String) -> String { "chromium-dir:" + relativePath }

    public static func relativePath(fromIdentifier id: String) -> String? {
        id.hasPrefix("chromium-dir:") ? String(id.dropFirst("chromium-dir:".count)) : nil
    }
}
