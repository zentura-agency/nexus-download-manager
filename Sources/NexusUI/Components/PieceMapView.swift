import SwiftUI
import NexusCore

/// State of one cell of the piece map. When the torrent has more pieces than cells, each cell
/// aggregates a contiguous bucket of pieces.
enum PieceCellState: Hashable, Sendable {
    case have, downloading, partial, missing

    var tone: StatusTone? {
        switch self {
        case .have: return .success
        case .downloading: return .info
        case .partial: return .warning
        case .missing: return nil
        }
    }
}

/// Pure helpers for the piece map (unit tested).
enum PieceMapLayout {
    /// Buckets `map` into at most `maxCells` cells.
    static func cells(for map: TorrentPieceMap, maxCells: Int) -> [PieceCellState] {
        guard map.pieceCount > 0, maxCells > 0 else { return [] }
        let downloading = Set(map.downloading)
        let bucket = max(1, Int((Double(map.pieceCount) / Double(maxCells)).rounded(.up)))
        var result: [PieceCellState] = []
        result.reserveCapacity(min(maxCells, map.pieceCount))
        var start = 0
        while start < map.pieceCount {
            let end = min(map.pieceCount, start + bucket)
            var have = 0
            var active = false
            for i in start..<end {
                if map.hasPiece(i) { have += 1 }
                if downloading.contains(i) { active = true }
            }
            let count = end - start
            if active { result.append(.downloading) }
            else if have == count { result.append(.have) }
            else if have > 0 { result.append(.partial) }
            else { result.append(.missing) }
            start = end
        }
        return result
    }

    /// Counts of have / downloading / missing pieces.
    static func counts(for map: TorrentPieceMap) -> (have: Int, downloading: Int, missing: Int) {
        let have = map.completedCount
        let downloading = Set(map.downloading).filter { $0 >= 0 && $0 < map.pieceCount && !map.hasPiece($0) }.count
        return (have, downloading, max(0, map.pieceCount - have - downloading))
    }
}

/// Grid visualization of a torrent's pieces (Canvas-drawn, scales to tens of thousands of pieces).
struct PieceMapView: View {
    var map: TorrentPieceMap
    var cellSize: CGFloat = 7
    var spacing: CGFloat = 1
    var height: CGFloat = 140

    var body: some View {
        GeometryReader { proxy in
            let columns = max(1, Int((proxy.size.width + spacing) / (cellSize + spacing)))
            let rows = max(1, Int((proxy.size.height + spacing) / (cellSize + spacing)))
            let cells = PieceMapLayout.cells(for: map, maxCells: columns * rows)
            Canvas { context, _ in
                for (i, cell) in cells.enumerated() {
                    let rect = CGRect(x: CGFloat(i % columns) * (cellSize + spacing),
                                      y: CGFloat(i / columns) * (cellSize + spacing),
                                      width: cellSize, height: cellSize)
                    let color = cell.tone?.color ?? Palette.track
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Piece map")
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        let c = PieceMapLayout.counts(for: map)
        return "\(c.have) of \(map.pieceCount) pieces downloaded, \(c.downloading) in progress, \(c.missing) missing"
    }
}

/// Legend for the piece map colors.
struct PieceMapLegend: View {
    var body: some View {
        HStack(spacing: Spacing.m) {
            item("Downloaded", tone: .success)
            item("Downloading", tone: .info)
            item("Partial", tone: .warning)
            HStack(spacing: Spacing.xs) {
                RoundedRectangle(cornerRadius: 1).fill(Palette.track).frame(width: 10, height: 10)
                Text("Missing")
            }
        }
        .font(Typography.caption)
        .foregroundStyle(Palette.secondaryLabel)
    }

    private func item(_ title: String, tone: StatusTone) -> some View {
        HStack(spacing: Spacing.xs) {
            RoundedRectangle(cornerRadius: 1).fill(tone.color).frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(title)
        }
    }
}
