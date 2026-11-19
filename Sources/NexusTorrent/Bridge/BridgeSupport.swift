import CLibtorrentBridge
import Foundation
import NexusCore

/// Maps bridge result codes to ``NexusError``.
enum BridgeError {
    static func make(_ rc: Int32, _ message: String, context: String) -> NexusError {
        let detail = message.isEmpty ? context : "\(context): \(message)"
        switch rc {
        case NX_ERR_DUPLICATE.rawValue: return .duplicate(detail)
        case NX_ERR_NOT_FOUND.rawValue: return .notFound("torrent \(context)")
        case NX_ERR_PARSE.rawValue: return .invalidTorrent(detail)
        case NX_ERR_NO_METADATA.rawValue: return .torrent("metadata not available (\(context))")
        case NX_ERR_INVALID_ARGUMENT.rawValue: return .invalidArgument(detail)
        case NX_ERR_IO.rawValue: return .fileSystem(detail)
        default: return .torrent(detail)
        }
    }
}

/// Thin wrapper over `pthread_rwlock_t` (heap-allocated so its address is stable).
final class ReadWriteLock: @unchecked Sendable {
    private let rw: UnsafeMutablePointer<pthread_rwlock_t>

    init() {
        rw = UnsafeMutablePointer<pthread_rwlock_t>.allocate(capacity: 1)
        rw.initialize(to: pthread_rwlock_t())
        pthread_rwlock_init(rw, nil)
    }

    deinit {
        pthread_rwlock_destroy(rw)
        rw.deinitialize(count: 1)
        rw.deallocate()
    }

    func read<R>(_ body: () throws -> R) rethrows -> R {
        pthread_rwlock_rdlock(rw)
        defer { pthread_rwlock_unlock(rw) }
        return try body()
    }

    func write<R>(_ body: () throws -> R) rethrows -> R {
        pthread_rwlock_wrlock(rw)
        defer { pthread_rwlock_unlock(rw) }
        return try body()
    }
}

/// Converts `nx_metadata` (libtorrent's view of a torrent) into ``TorrentMetadataInfo``.
enum MetadataConverter {
    static func convert(_ m: nx_metadata) -> TorrentMetadataInfo {
        var files: [TorrentFileEntry] = []
        if let f = m.files {
            files.reserveCapacity(m.file_count)
            for i in 0..<m.file_count { files.append(BridgeFile(index: i, f[i]).entry) }
        }
        var tiers: [Int: [String]] = [:]
        if let urls = m.tracker_urls, let t = m.tracker_tiers {
            for i in 0..<m.tracker_count {
                tiers[Int(t[i]), default: []].append(cString(urls[i]))
            }
        }
        var seeds: [String] = []
        if let w = m.web_seeds {
            for i in 0..<m.web_seed_count { seeds.append(cString(w[i])) }
        }
        let v1 = cTupleString(m.info_hash_v1)
        let v2 = cTupleString(m.info_hash_v2)
        let version: TorrentProtocolVersion
        switch m.protocol_version {
        case Int32(NX_PROTOCOL_HYBRID.rawValue): version = .hybrid
        case Int32(NX_PROTOCOL_V2.rawValue): version = .v2
        case Int32(NX_PROTOCOL_V1.rawValue): version = .v1
        default: version = .unknown
        }
        let comment = cString(m.comment)
        let creator = cString(m.creator)
        return TorrentMetadataInfo(
            name: cString(m.name), infoHashV1: v1.isEmpty ? nil : v1, infoHashV2: v2.isEmpty ? nil : v2,
            protocolVersion: version, totalSize: m.total_size, pieceLength: Int(m.piece_length),
            pieceCount: Int(m.piece_count), files: files.map { var e = $0; e.priority = $0.isPadFile ? .skip : .normal; return e },
            isPrivate: m.is_private != 0,
            trackers: tiers.keys.sorted().compactMap { tiers[$0] }, webSeeds: seeds,
            comment: comment.isEmpty ? nil : comment, createdBy: creator.isEmpty ? nil : creator,
            creationDate: m.creation_date > 0 ? Date(timeIntervalSince1970: TimeInterval(m.creation_date)) : nil)
    }
}
