import SwiftUI
import NexusCore

/// Geometry of one segment within the bar, as fractions of the full width (pure, testable).
struct SegmentLayout: Hashable, Sendable {
    var index: Int
    /// Start offset as a fraction of the total size (0...1).
    var x: Double
    /// Width of the segment's byte range as a fraction of the total size.
    var width: Double
    /// Downloaded part of the segment as a fraction of the segment (0...1).
    var fill: Double
    var isActive: Bool

    /// Computes layouts for segments of a file of `totalBytes`. Segments are sorted by start offset;
    /// invalid ranges are dropped.
    static func layouts(for segments: [SegmentProgress], totalBytes: Int64?) -> [SegmentLayout] {
        let valid = segments.filter { $0.end >= $0.start && $0.start >= 0 }
        let total = totalBytes ?? valid.map { $0.end + 1 }.max() ?? 0
        guard total > 0 else { return [] }
        return valid.sorted { $0.start < $1.start }.map { s in
            let length = Double(s.end - s.start + 1)
            return SegmentLayout(
                index: s.index,
                x: min(1, Double(s.start) / Double(total)),
                width: min(1, length / Double(total)),
                fill: length > 0 ? min(1, max(0, Double(s.downloaded) / length)) : 0,
                isActive: s.isActive
            )
        }
    }
}

/// Visualizes a multi-connection download: each segment's byte range is drawn at its position in
/// the file with its downloaded portion filled. Active segments use the accent tone.
struct SegmentedProgressBar: View {
    var segments: [SegmentProgress]
    var totalBytes: Int64?
    var height: CGFloat = 14

    var body: some View {
        let layouts = SegmentLayout.layouts(for: segments, totalBytes: totalBytes)
        Canvas { context, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: Radius.s)
            context.fill(track, with: .color(Palette.track))
            for layout in layouts {
                let x = layout.x * size.width
                let w = max(1, layout.width * size.width)
                let filled = CGRect(x: x, y: 0, width: w * layout.fill, height: size.height)
                context.fill(Path(filled), with: .color(layout.isActive ? StatusTone.info.color : StatusTone.success.color))
                // Segment boundary marker.
                let marker = CGRect(x: x, y: 0, width: 1, height: size.height)
                context.fill(Path(marker), with: .color(Palette.separator))
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: Radius.s))
        .accessibilityElement()
        .accessibilityLabel("Segments")
        .accessibilityValue(accessibilityValue(layouts))
    }

    private func accessibilityValue(_ layouts: [SegmentLayout]) -> String {
        guard !layouts.isEmpty else { return "No segment information" }
        let done = layouts.reduce(0.0) { $0 + $1.width * $1.fill }
        let active = layouts.filter(\.isActive).count
        return "\(layouts.count) segments, \(active) active, \(Formatting.percent(done)) complete"
    }
}

/// Table listing each segment's byte range and fill (shown below the bar in the inspector).
struct SegmentListView: View {
    var segments: [SegmentProgress]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            ForEach(segments.sorted { $0.start < $1.start }, id: \.index) { s in
                let length = s.end - s.start + 1
                HStack(spacing: Spacing.s) {
                    Image(systemName: s.isActive ? "bolt.fill" : "circle")
                        .foregroundStyle(s.isActive ? StatusTone.info.color : Palette.tertiaryLabel)
                        .accessibilityHidden(true)
                    Text("#\(s.index)")
                        .font(Typography.monoCaption)
                    Text("\(s.start)–\(s.end)")
                        .font(Typography.monoCaption)
                        .foregroundStyle(Palette.secondaryLabel)
                        .lineLimit(1)
                    Spacer(minLength: Spacing.s)
                    Text(Formatting.percent(length > 0 ? Double(s.downloaded) / Double(length) : 0))
                        .font(Typography.monoCaption)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Segment \(s.index)\(s.isActive ? ", active" : "")")
            }
        }
    }
}
