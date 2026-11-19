import Foundation
import NexusCore
import NexusNetworking
import NexusTorrent

/// Headless launch check used by `scripts/build-release.sh` against the built bundle:
/// bootstraps the real composition root (SQLite, migrations, settings, download engine,
/// libtorrent session, browser IPC listener), verifies each piece, then shuts down cleanly.
///
/// Network isolation: the torrent session listens on loopback only with DHT/LSD/UPnP/NAT-PMP
/// disabled, secrets go to an in-memory store, and browser manifests are not touched, so the
/// check never contacts the internet or modifies the user's browsers or Keychain.
enum SmokeTest {
    static func run(appVersion: String) async -> Int32 {
        // Isolated by default: without NEXUS_DATA_DIR, use a throwaway folder (never the user's data).
        let env = ProcessInfo.processInfo.environment
        let paths = env["NEXUS_DATA_DIR"].map { _ in AppPaths.current() }
            ?? AppPaths(root: URL(fileURLWithPath: "/tmp/nexus-smoke-\(UUID().uuidString.prefix(8))", isDirectory: true))
        defer { if env["NEXUS_DATA_DIR"] == nil { try? FileManager.default.removeItem(at: paths.root) } }
        func check(_ ok: Bool, _ label: String) -> Bool {
            print("[smoke] \(ok ? "ok  " : "FAIL") \(label)")
            return ok
        }
        do {
            var options = DependencyContainer.Options()
            options.secrets = InMemorySecretStore()
            options.autoIntegrateBrowsers = false
            options.torrentOverrides = TorrentSessionOverrides(
                listenInterfaces: "127.0.0.1:0", disableDHT: true, disableDHTBootstrap: true,
                disableLSD: true, disableUPnP: true, disableNATPMP: true)
            let container = try DependencyContainer(paths: paths, appVersion: appVersion, options: options)
            let problems = await container.startServices()
            var ok = check(problems.isEmpty, "services started \(problems.isEmpty ? "" : problems.joined(separator: "; "))")
            ok = check(FileManager.default.fileExists(atPath: paths.databaseURL.path), "SQLite database at \(paths.databaseURL.path)") && ok
            let migrations = (try? await container.services.database.appliedMigrations()) ?? []
            ok = check(!migrations.isEmpty, "migrations applied: \(migrations.joined(separator: ", "))") && ok
            let integrity = (try? await container.services.database.integrityCheck()) ?? "error"
            ok = check(integrity == "ok", "database integrity_check = \(integrity)") && ok
            let queues = (try? await container.services.queues.fetchAll()) ?? []
            ok = check(queues.contains(where: \.isDefault), "default queue present") && ok
            let categories = (try? await container.services.categories.fetchAll()) ?? []
            ok = check(categories.count >= 6, "\(categories.count) categories seeded") && ok
            try await container.settings.update { $0.general.theme = .dark }
            let reloaded = try await GRDBSettingsProbe.theme(container)
            ok = check(reloaded == .dark, "settings persisted (theme = \(reloaded.rawValue))") && ok
            let stats = await container.torrents.sessionStats()
            ok = check(stats.isListening || stats.listenPort != nil, "libtorrent session listening on port \(stats.listenPort.map(String.init) ?? "?")") && ok
            ok = check(await container.browser.isListening(), "browser IPC listening at \(paths.ipcSocketURL.path)") && ok
            ok = check(await container.downloads.activeCount() == 0, "download engine idle") && ok
            ok = check(!AppPaths.defaultDownloadsDirectory.path.isEmpty, "default download directory \(AppPaths.defaultDownloadsDirectory.path)") && ok
            await container.shutdown()
            print(ok ? "SMOKE-TEST-PASSED" : "SMOKE-TEST-FAILED")
            return ok ? 0 : 1
        } catch {
            print("[smoke] FAIL bootstrap: \(error.localizedDescription)")
            print("SMOKE-TEST-FAILED")
            return 1
        }
    }
}

/// Reads the theme back through a fresh repository (proves it reached SQLite, not just memory).
enum GRDBSettingsProbe {
    static func theme(_ container: DependencyContainer) async throws -> AppTheme {
        let repo = NexusPersistenceAccess.settingsRepository(container)
        return try await repo.load().general.theme
    }
}

import NexusPersistence
enum NexusPersistenceAccess {
    static func settingsRepository(_ c: DependencyContainer) -> any SettingsRepository {
        GRDBSettingsRepository(database: c.database)
    }
}
