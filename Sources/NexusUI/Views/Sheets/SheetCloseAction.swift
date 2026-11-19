import SwiftUI

/// Close action injected when a sheet's content is hosted outside a sheet (e.g. in the floating
/// download pop-up panel). Sheets call their local `dismiss()`, which uses this action when present
/// and SwiftUI's `DismissAction` otherwise.
struct PromptCloseAction: Sendable {
    let action: @MainActor @Sendable () -> Void
    @MainActor func callAsFunction() { action() }
}

private struct PromptCloseKey: EnvironmentKey {
    static let defaultValue: PromptCloseAction? = nil
}

extension EnvironmentValues {
    var promptClose: PromptCloseAction? {
        get { self[PromptCloseKey.self] }
        set { self[PromptCloseKey.self] = newValue }
    }
}
