import CLibtorrentBridge
import Foundation
import NexusCore

/// Piece map queries and persistence scheduling.
struct PieceManager {
    private var lastPersisted: [UUID: Date] = [:]

    /// Converts the bridge piece info (copies all buffers).
    static func map(from info: nx_piece_info) -> TorrentPieceMap {
        let have = info.have.map { Data(bytes: $0, count: info.have_len) } ?? Data()
        var downloading: [Int] = []
        if let d = info.downloading {
            downloading = (0..<info.downloading_count).map { Int(d[$0]) }
        }
        var availability: [Int] = []
        if let a = info.availability {
            availability = (0..<info.availability_count).map { Int(a[$0]) }
        }
        return TorrentPieceMap(pieceCount: Int(info.piece_count), have: have, downloading: downloading,
                               availability: availability)
    }

    /// Whether a torrent's piece map should be written now.
    mutating func shouldPersist(_ id: UUID, now: Date, interval: TimeInterval) -> Bool {
        if let last = lastPersisted[id], now.timeIntervalSince(last) < interval { return false }
        lastPersisted[id] = now
        return true
    }

    mutating func forget(_ id: UUID) {
        lastPersisted.removeValue(forKey: id)
    }
}
