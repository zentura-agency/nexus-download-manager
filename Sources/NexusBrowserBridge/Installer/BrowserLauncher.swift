import AppKit
import SafariServices
import NexusCore

/// Platform actions used by browser setup (injectable so tests never launch browsers).
public protocol BrowserLaunching: Sendable {
    func applicationURL(bundleID: String) -> URL?
    /// Opens `pageURL` (e.g. `chrome://extensions`) in the browser at `appURL`.
    func open(pageURL: URL, inBrowserAt appURL: URL) async throws
    /// Opens Safari's extension settings with Nexus selected.
    func showSafariExtensionSettings(extensionBundleID: String) async throws
}

public struct SystemBrowserLauncher: BrowserLaunching {
    public init() {}

    public func applicationURL(bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    public func open(pageURL: URL, inBrowserAt appURL: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open([pageURL], withApplicationAt: appURL, configuration: configuration)
        } catch {
            throw NexusError.unsupported("Couldn't open \(pageURL.absoluteString) in \(appURL.deletingPathExtension().lastPathComponent): \(error.localizedDescription)")
        }
    }

    public func showSafariExtensionSettings(extensionBundleID: String) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            SFSafariApplication.showPreferencesForExtension(withIdentifier: extensionBundleID) { error in
                if let error {
                    c.resume(throwing: NexusError.unsupported("Safari couldn't show the Nexus extension: \(error.localizedDescription). Open Safari → Settings → Extensions."))
                } else {
                    c.resume()
                }
            }
        }
    }
}
