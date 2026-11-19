import Foundation
import NexusCore

/// Settings persistence and live application.
extension AppModel {
    /// Applies `mutate` optimistically, persists it through `SettingsService.update` and applies the
    /// stored value live. Reverts and reports on failure.
    @discardableResult
    func updateSettings(_ mutate: @escaping @Sendable (inout AppSettings) -> Void) async -> Bool {
        var optimistic = settings
        mutate(&optimistic)
        settings = optimistic.sanitized()
        do {
            let stored = try await settingsWriter.update(services.settings, mutate)
            await applySettingsChange(stored)
            return true
        } catch {
            settings = appliedSettings
            coordinator.report(error, context: "Saving settings")
            return false
        }
    }

    /// Applies the theme immediately through ``ThemeManager`` and persists `settings.general.theme`;
    /// the previous theme is restored when saving fails.
    func selectTheme(_ newTheme: AppTheme) async {
        let previous = theme.current
        theme.apply(newTheme)
        if !(await updateSettings { $0.general.theme = newTheme }) {
            theme.apply(previous)
        }
    }

    /// Registers/unregisters the login item and records the preference.
    func setLaunchAtLogin(_ enabled: Bool) async {
        do {
            try LoginItem.setEnabled(enabled)
            await updateSettings { $0.general.launchAtLogin = enabled }
        } catch {
            coordinator.report(error, context: enabled ? "Enable launch at login" : "Disable launch at login")
            await updateSettings { $0.general.launchAtLogin = LoginItem.isEnabled }
        }
    }

    /// Saves (or clears, when empty) the proxy password through the composition root's hook.
    func saveProxyPassword(_ password: String) async -> Bool {
        guard let hook = savePassword else {
            coordinator.report(NexusError.unsupported("Password storage is not configured."), context: "Proxy password")
            return false
        }
        let value: String? = password.isEmpty ? nil : password
        do {
            try await hook(value)
        } catch {
            coordinator.report(error, context: "Proxy password")
            return false
        }
        return await updateSettings { $0.downloads.proxy.hasPassword = value != nil }
    }

    /// Removes the selected Recent Activity entries (not the downloads or their files).
    func removeHistory(ids: Set<Int64>) async {
        guard !ids.isEmpty else { return }
        if await perform("Remove activity", { try await services.history.delete(ids: Array(ids)) }) {
            await refreshHistory()
            coordinator.inform("Activity removed", "\(ids.count) entr\(ids.count == 1 ? "y" : "ies") removed. Downloads and files were not changed.", style: .success)
        }
    }

    func clearHistory() async {
        if await perform("Clear history", { try await services.history.clear() }) {
            await refreshHistory()
            coordinator.inform("History cleared", "All activity history was deleted.", style: .success)
        }
    }
}
