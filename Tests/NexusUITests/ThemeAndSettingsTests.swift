import Testing
import AppKit
@testable import NexusCore
@testable import NexusUI

/// Records values passed to the proxy password hook.
actor PasswordBox {
    private(set) var values: [String?] = []
    func record(_ value: String?) { values.append(value) }
}

extension StatefulUITests {
    @Suite("Theme manager")
    @MainActor
    struct ThemeTests {
        @Test("Themes map to NSAppearance (system = nil)")
        func mapping() {
            #expect(ThemeManager.appearance(for: .system) == nil)
            #expect(ThemeManager.appearance(for: .light)?.name == .aqua)
            #expect(ThemeManager.appearance(for: .dark)?.name == .darkAqua)
        }

        @Test("apply sets NSApp.appearance app-wide")
        func apply() {
            let manager = ThemeManager()
            manager.apply(.dark)
            #expect(NSApplication.shared.appearance?.name == .darkAqua)
            #expect(manager.current == .dark)
            manager.apply(.light)
            #expect(NSApplication.shared.appearance?.name == .aqua)
            manager.apply(.system)
            #expect(NSApplication.shared.appearance == nil)
        }

        @Test("select persists the theme through SettingsService", arguments: [AppTheme.light, .dark, .system])
        func persists(theme: AppTheme) async throws {
            var initial = AppSettings()
            initial.general.theme = theme == .dark ? .light : .dark
            let repository = RecordingSettingsRepository(initial)
            let service = SettingsService(repository: repository, initial: initial)
            let manager = ThemeManager()
            try await manager.select(theme, persistingTo: service)
            #expect(await repository.current.general.theme == theme)
            #expect(await repository.saves.count == 1)
            #expect(NSApplication.shared.appearance?.name == ThemeManager.appearance(for: theme)?.name)
            manager.apply(.system)
        }

        @Test("A failed save restores the previous theme")
        func failedSave() async {
            let repository = RecordingSettingsRepository()
            await repository.setFailSaves(true)
            let service = SettingsService(repository: repository)
            let manager = ThemeManager()
            manager.apply(.light)
            await #expect(throws: NexusError.self) { try await manager.select(.dark, persistingTo: service) }
            #expect(manager.current == .light)
            #expect(NSApplication.shared.appearance?.name == .aqua)
            manager.apply(.system)
        }

        @Test("AppModel.selectTheme persists and applies")
        func modelTheme() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer {
                model.stop()
                model.theme.apply(.system)
            }
            await model.selectTheme(.dark)
            #expect(model.settings.general.theme == .dark)
            #expect(await env.settingsRepository.current.general.theme == .dark)
            #expect(NSApplication.shared.appearance?.name == .darkAqua)
        }
    }

    @Suite("Settings persistence")
    @MainActor
    struct SettingsTests {
        @Test("updateSettings persists through the repository and updates the model")
        func update() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let ok = await model.updateSettings { $0.downloads.connectionsPerDownload = 16 }
            #expect(ok)
            #expect(model.settings.downloads.connectionsPerDownload == 16)
            #expect(await env.settingsRepository.current.downloads.connectionsPerDownload == 16)
            await model.updateSettings { $0.downloads.connectionsPerDownload = 99 }
            #expect(model.settings.downloads.connectionsPerDownload == 32, "values are sanitized")
            #expect(await env.settingsRepository.current.downloads.connectionsPerDownload == 32)
        }

        @Test("Settings view model bindings persist on change")
        func bindings() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = SettingsViewModel(model: model)
            vm.binding(\.general.organizeByCategory).wrappedValue = false
            vm.binding(\.torrents.encryption).wrappedValue = .forced
            vm.listBinding(\.browser.excludedDomains).wrappedValue = "Example.com, ads.example ,"
            #expect(await eventually { await env.settingsRepository.current.general.organizeByCategory == false })
            #expect(await eventually { await env.settingsRepository.current.torrents.encryption == .forced })
            #expect(await eventually { await env.settingsRepository.current.browser.excludedDomains == ["example.com", "ads.example"] })
            #expect(await eventually { await env.torrents.appliedSettings.last?.encryption == .forced })
            #expect(vm.binding(\.general.organizeByCategory).wrappedValue == false)
        }

        @Test("Overlapping settings writes are serialized so none is lost")
        func serializedWrites() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            async let a = model.updateSettings { $0.general.organizeByCategory = false }
            async let b = model.updateSettings { $0.general.monitorClipboard = true }
            async let c = model.updateSettings { $0.downloads.maxRetries = 9 }
            let results = await [a, b, c]
            #expect(results == [true, true, true])
            let stored = await env.settingsRepository.current
            #expect(stored.general.organizeByCategory == false)
            #expect(stored.general.monitorClipboard)
            #expect(stored.downloads.maxRetries == 9)
            #expect(model.settings == stored)
        }

        @Test("A failed save reverts the value and shows a banner")
        func failure() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            await env.settingsRepository.setFailSaves(true)
            let ok = await model.updateSettings { $0.general.showNotifications = false }
            #expect(!ok)
            #expect(model.settings.general.showNotifications == true)
            #expect(model.coordinator.banners.contains { $0.style == .error })
        }

        @Test("Proxy password goes through the composition root's hook")
        func proxyPassword() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            #expect(await model.saveProxyPassword("x") == false, "no hook configured")
            let box = PasswordBox()
            model.savePassword = { value in await box.record(value) }
            #expect(await model.saveProxyPassword("secret"))
            #expect(model.settings.downloads.proxy.hasPassword)
            #expect(await model.saveProxyPassword(""))
            #expect(!model.settings.downloads.proxy.hasPassword)
            #expect(await box.values == ["secret", nil])
            #expect(await env.settingsRepository.current.downloads.proxy.hasPassword == false)
        }

        @Test("Clearing history and retention use the history repository")
        func history() async {
            let env = TestEnvironment.make(history: [HistoryEntry(kind: .completed, title: "x")])
            let model = await env.startedModel()
            defer { model.stop() }
            #expect(model.recentHistory.count == 1)
            await model.clearHistory()
            #expect(await env.history.clearCount == 1)
            #expect(model.recentHistory.isEmpty)
            await model.updateSettings { $0.privacy.historyRetentionDays = 30 }
            #expect(await env.history.purgedBefore.count == 1)
        }

        @Test("Database maintenance runs through DatabaseMaintenance")
        func database() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = SettingsViewModel(model: model)
            await vm.loadDatabaseInfo()
            #expect(vm.databaseSize == 4096)
            #expect(vm.migrations == ["v1_initial", "v2_torrents"])
            await vm.integrityCheck()
            #expect(vm.integrityResult == "ok")
            await vm.vacuum()
            vm.pendingRestoreURL = URL(fileURLWithPath: "/tmp/nexus-backup.sqlite")
            await vm.confirmRestore()
            #expect(await env.database.calls == ["integrity", "vacuum", "restore"])
            #expect(model.loadState == .loaded, "the model reloads after a restore")
        }
    }
}
