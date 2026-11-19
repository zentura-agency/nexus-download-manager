import AppKit
import Observation
import NexusCore

/// Applies the user's ``AppTheme`` app-wide by setting `NSApp.appearance`, so every window, sheet,
/// menu, popover, the menu bar extra and the Settings window follow the same appearance.
@MainActor @Observable
public final class ThemeManager {
    /// Theme currently applied.
    public private(set) var current: AppTheme = .system

    public init() {}

    /// Appearance for a theme: `nil` follows the system, otherwise Aqua or Dark Aqua.
    public static func appearance(for theme: AppTheme) -> NSAppearance? {
        switch theme {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    /// Applies `theme` to the running application without persisting it.
    public func apply(_ theme: AppTheme) {
        current = theme
        NSApplication.shared.appearance = Self.appearance(for: theme)
    }

    /// Applies `theme` and persists it in `settings.general.theme`.
    /// On a persistence failure the previously applied theme is restored and the error rethrown.
    @discardableResult
    public func select(_ theme: AppTheme, persistingTo settings: SettingsService) async throws -> AppSettings {
        let previous = current
        apply(theme)
        do {
            return try await settings.update { $0.general.theme = theme }
        } catch {
            apply(previous)
            throw error
        }
    }
}
