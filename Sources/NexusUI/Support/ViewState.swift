import SwiftUI

/// Alias for SwiftUI's `State` property wrapper.
///
/// With the macOS 27 SDK, `@State` resolves to the `SwiftUIMacros.StateMacro` attached macro whose
/// compiler plugin ships only with Xcode, not with the Command Line Tools this package is built with.
/// Spelling the wrapper through a type alias selects the `State` property wrapper struct directly,
/// which behaves identically (same storage, same `$binding` projection) on every supported SDK.
typealias ViewState<Value> = SwiftUI.State<Value>
