import SwiftUI
import NexusCore

/// Colored status label with a symbol. Color is never the only carrier of meaning: the text and
/// symbol always describe the state as well.
struct StatusBadge: View {
    var title: String
    var symbolName: String
    var tone: StatusTone
    /// L1: on a selected (accent-colored) row the tone color nearly vanishes; use the
    /// system's selected-text color there instead.
    @Environment(\.backgroundProminence) private var prominence

    init(title: String, symbolName: String, tone: StatusTone) {
        self.title = title
        self.symbolName = symbolName
        self.tone = tone
    }

    init(_ status: DownloadStatus) {
        self.init(title: status.displayName, symbolName: status.symbolName, tone: status.tone)
    }

    init(_ state: TorrentState) {
        self.init(title: state.displayName, symbolName: state.symbolName, tone: state.tone)
    }

    var body: some View {
        Label {
            Text(title).lineLimit(1)
        } icon: {
            Image(systemName: symbolName)
        }
        .font(Typography.caption.weight(.medium))
        .foregroundStyle(Self.foreground(tone: tone, prominence: prominence))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(title)")
    }
}

extension StatusBadge {
    static func foreground(tone: StatusTone, prominence: BackgroundProminence) -> Color {
        prominence == .increased ? Color(nsColor: .alternateSelectedControlTextColor) : tone.color
    }
}

/// Download/upload speed with a direction arrow. Uses monospaced digits so columns don't jitter.
struct SpeedLabel: View {
    enum Direction { case down, up }
    var bytesPerSecond: Double
    var direction: Direction = .down

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            Image(systemName: direction == .down ? "arrow.down" : "arrow.up")
                .foregroundStyle(direction == .down ? StatusTone.info.color : StatusTone.seeding.color)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(Formatting.speed(bytesPerSecond))
                .font(Typography.numeric)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(direction == .down ? "Download speed" : "Upload speed")
        .accessibilityValue(Formatting.speed(bytesPerSecond))
    }
}
