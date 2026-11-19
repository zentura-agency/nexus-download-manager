import SwiftUI
import NexusCore

/// Thin capsule progress bar. `fraction == nil` renders an indeterminate (striped-free, empty) track
/// and announces "Unknown size" to VoiceOver.
struct ProgressBar: View {
    var fraction: Double?
    var tone: StatusTone = .info
    var height: CGFloat = 6
    var accessibilityTitle: String = "Progress"

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                if let f = fraction {
                    Capsule()
                        .fill(tone.color)
                        .frame(width: max(0, min(1, f)) * proxy.size.width)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(fraction.map { Formatting.percent($0) } ?? "Unknown size")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Progress bar plus a percentage label, used in table cells.
struct ProgressWithPercent: View {
    var fraction: Double?
    var tone: StatusTone

    var body: some View {
        HStack(spacing: Spacing.s) {
            ProgressBar(fraction: fraction, tone: tone)
            Text(Formatting.percent(fraction))
                .font(Typography.monoCaption)
                .foregroundStyle(Palette.secondaryLabel)
                .frame(minWidth: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
