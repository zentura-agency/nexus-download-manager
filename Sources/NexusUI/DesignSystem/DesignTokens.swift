import SwiftUI
import AppKit

/// Spacing scale in points. Use these instead of literal paddings so layouts stay consistent.
enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

/// Corner radii.
enum Radius {
    static let s: CGFloat = 4
    static let m: CGFloat = 8
    static let l: CGFloat = 12
}

/// Typography tokens. All fonts are derived from text styles so they follow Dynamic Type /
/// the system text size preference.
enum Typography {
    static let screenTitle = Font.title2.weight(.semibold)
    static let sectionTitle = Font.headline
    static let body = Font.body
    static let secondary = Font.callout
    static let caption = Font.caption
    static let metric = Font.title.weight(.semibold).monospacedDigit()
    static let metricSmall = Font.title3.weight(.medium).monospacedDigit()
    static let numeric = Font.body.monospacedDigit()
    static let mono = Font.body.monospaced()
    static let monoCaption = Font.caption.monospaced()
}

/// Semantic colors. Every color is a system dynamic color, so it adapts to light/dark
/// appearance, increased contrast and the user's accent color automatically.
enum Palette {
    static let label = Color(nsColor: .labelColor)
    static let secondaryLabel = Color(nsColor: .secondaryLabelColor)
    static let tertiaryLabel = Color(nsColor: .tertiaryLabelColor)
    static let accent = Color(nsColor: .controlAccentColor)
    static let windowBackground = Color(nsColor: .windowBackgroundColor)
    static let controlBackground = Color(nsColor: .controlBackgroundColor)
    static let underPageBackground = Color(nsColor: .underPageBackgroundColor)
    static let separator = Color(nsColor: .separatorColor)
    static let track = Color(nsColor: .quaternaryLabelColor)
    static let selectedContent = Color(nsColor: .selectedContentBackgroundColor)
}
