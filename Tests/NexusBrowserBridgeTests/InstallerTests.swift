import Foundation
import NexusCore
import Testing
@testable import NexusBrowserBridge

@Suite("Native host manifest installer")
struct InstallerTests {
    private let hostPath = "/Applications/NexusDownloadManager.app/Contents/MacOS/nexus-native-host"

    private func json(at url: URL) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try #require(object as? [String: Any])
    }

    @Test("Chrome manifest is written with the extension origin; other Chromium browsers only if present")
    func chrome() throws {
        let home = try TestPaths.tempDirectory()
        defer { TestPaths.remove(home) }
        let support = home.appendingPathComponent("Library/Application Support")
        try FileManager.default.createDirectory(at: support.appendingPathComponent("BraveSoftware/Brave-Browser"),
                                                withIntermediateDirectories: true)
        let installer = NativeHostManifestInstaller(homeDirectory: home, hostExecutableURL: URL(fileURLWithPath: hostPath))
        let written = try installer.install(for: .chrome)
        let chromeURL = support.appendingPathComponent("Google/Chrome/NativeMessagingHosts/com.nexusdm.native_host.json")
        let braveURL = support.appendingPathComponent("BraveSoftware/Brave-Browser/NativeMessagingHosts/com.nexusdm.native_host.json")
        #expect(Set(written.map(\.standardizedFileURL.path)) == Set([chromeURL.path, braveURL.path]))
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("Chromium").path))
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("Microsoft Edge").path))

        let manifest = try json(at: chromeURL)
        #expect(manifest["name"] as? String == "com.nexusdm.native_host")
        #expect(manifest["type"] as? String == "stdio")
        #expect(manifest["path"] as? String == hostPath)
        #expect(manifest["allowed_origins"] as? [String] == ["chrome-extension://\(ChromeExtensionIdentity.extensionID)/"])
        #expect(manifest["allowed_extensions"] == nil)
        #expect(installer.isInstalled(for: .chrome))

        try installer.uninstall(for: .chrome)
        #expect(!FileManager.default.fileExists(atPath: chromeURL.path))
        #expect(!FileManager.default.fileExists(atPath: braveURL.path))
        #expect(!installer.isInstalled(for: .chrome))
    }

    @Test("Firefox manifest lists the add-on id; uninstall removes it")
    func firefox() throws {
        let home = try TestPaths.tempDirectory()
        defer { TestPaths.remove(home) }
        let installer = NativeHostManifestInstaller(homeDirectory: home, hostExecutableURL: URL(fileURLWithPath: hostPath))
        #expect(!installer.isInstalled(for: .firefox))
        try installer.install(for: .firefox)
        let url = home.appendingPathComponent("Library/Application Support/Mozilla/NativeMessagingHosts/com.nexusdm.native_host.json")
        let manifest = try json(at: url)
        #expect(manifest["allowed_extensions"] as? [String] == ["nexus-download-manager@nexusdm.app"])
        #expect(manifest["allowed_origins"] == nil)
        #expect(manifest["path"] as? String == hostPath)
        #expect(installer.isInstalled(for: .firefox))
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o644)
        try installer.uninstall(for: .firefox)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        // Uninstalling twice is harmless.
        try installer.uninstall(for: .firefox)
    }

    @Test("A manifest pointing at another host binary is not reported as installed")
    func staleManifest() throws {
        let home = try TestPaths.tempDirectory()
        defer { TestPaths.remove(home) }
        try NativeHostManifestInstaller(homeDirectory: home, hostExecutableURL: URL(fileURLWithPath: "/old/path/host")).install(for: .firefox)
        let installer = NativeHostManifestInstaller(homeDirectory: home, hostExecutableURL: URL(fileURLWithPath: hostPath))
        #expect(!installer.isInstalled(for: .firefox))
    }

    @Test("Safari has no native messaging manifest")
    func safari() throws {
        let home = try TestPaths.tempDirectory()
        defer { TestPaths.remove(home) }
        let installer = NativeHostManifestInstaller(homeDirectory: home, hostExecutableURL: URL(fileURLWithPath: hostPath))
        #expect(throws: NexusError.self) { try installer.install(for: .safari) }
        #expect(installer.manifestURLs(for: .safari).isEmpty)
    }

    @Test("Chrome extension ID recomputed from the manifest key equals the installer constant")
    func chromeExtensionID() throws {
        let manifestURL = TestPaths.packageRoot.appendingPathComponent("BrowserExtensions/chrome/manifest.json")
        let manifest = try json(at: manifestURL)
        let key = try #require(manifest["key"] as? String)
        #expect(key == ChromeExtensionIdentity.publicKeyBase64)
        let computed = try #require(ChromeExtensionIdentity.extensionID(publicKeyBase64: key))
        #expect(computed == ChromeExtensionIdentity.extensionID)
        #expect(computed == NativeHostManifestInstaller.chromeExtensionID)
        #expect(computed.count == 32)
        #expect(computed.allSatisfy { ("a"..."p").contains($0) })
        #expect(ChromeExtensionIdentity.extensionID(publicKeyBase64: "not base64!") == nil)
    }

    @Test("Firefox manifest id matches the installer constant")
    func firefoxID() throws {
        let manifestURL = TestPaths.packageRoot.appendingPathComponent("BrowserExtensions/firefox/manifest.json")
        let manifest = try json(at: manifestURL)
        let settings = try #require(manifest["browser_specific_settings"] as? [String: Any])
        let gecko = try #require(settings["gecko"] as? [String: Any])
        #expect(gecko["id"] as? String == NativeHostManifestInstaller.firefoxExtensionID)
        #expect(gecko["strict_min_version"] as? String == "128.0")
    }
}
