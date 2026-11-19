import CLibtorrentBridge
import Foundation
import NexusCore

/// "Create Torrent" feature: builds .torrent files with libtorrent (create_torrent +
/// set_piece_hashes). Hashing reads the whole source, so call it off the main thread.
public enum TorrentCreator {
    public enum Mode: Sendable, Hashable {
        /// v1 + v2 (BEP 52 hybrid, libtorrent's default).
        case hybrid
        case v1Only
        case v2Only
    }

    public struct Options: Sendable, Hashable {
        /// Piece size in bytes (power of two ≥ 16 KiB); 0 = automatic.
        public var pieceSize: Int
        public var isPrivate: Bool
        public var mode: Mode
        /// Announce tiers (outer array = tier).
        public var trackers: [[String]]
        public var webSeeds: [String]
        public var comment: String?
        public var creator: String?
        public var creationDate: Date?

        public init(pieceSize: Int = 0, isPrivate: Bool = false, mode: Mode = .hybrid, trackers: [[String]] = [],
                    webSeeds: [String] = [], comment: String? = nil, creator: String? = nil,
                    creationDate: Date? = nil) {
            self.pieceSize = pieceSize
            self.isPrivate = isPrivate
            self.mode = mode
            self.trackers = trackers
            self.webSeeds = webSeeds
            self.comment = comment
            self.creator = creator
            self.creationDate = creationDate
        }
    }

    /// Creates a .torrent for a file or directory and returns its bencoded bytes.
    public static func create(source: URL, options: Options = Options()) async throws -> Data {
        try Task.checkCancellation()
        let path = source.standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: path) else { throw NexusError.notFound(path) }
        if options.pieceSize != 0 {
            guard options.pieceSize >= TorrentParser.minPieceLength, options.pieceSize & (options.pieceSize - 1) == 0 else {
                throw NexusError.invalidArgument("piece size must be a power of two ≥ 16 KiB")
            }
        }
        var flatTrackers: [(String, Int)] = []
        for (tier, urls) in options.trackers.enumerated() {
            for url in urls {
                try TrackerURLValidator.validate(url)
                flatTrackers.append((url, tier))
            }
        }
        let opts = options
        return try await Task.detached(priority: .utility) {
            try createSync(path: path, options: opts, trackers: flatTrackers)
        }.value
    }

    private static func createSync(path: String, options: Options, trackers: [(String, Int)]) throws -> Data {
        let strings = CStringBag()
        defer { strings.free() }
        let urlPtrs: [UnsafePointer<CChar>?] = trackers.map { strings.add($0.0) }
        let tiers: [Int32] = trackers.map { Int32(clamping: $0.1) }
        let seedPtrs: [UnsafePointer<CChar>?] = options.webSeeds.map { strings.add($0) }
        var params = nx_create_params()
        params.source_path = strings.add(path)
        params.piece_size = Int32(clamping: options.pieceSize)
        params.is_private = options.isPrivate ? 1 : 0
        switch options.mode {
        case .hybrid: params.mode = Int32(NX_CREATE_HYBRID.rawValue)
        case .v1Only: params.mode = Int32(NX_CREATE_V1_ONLY.rawValue)
        case .v2Only: params.mode = Int32(NX_CREATE_V2_ONLY.rawValue)
        }
        params.comment = strings.add(options.comment)
        params.creator = strings.add(options.creator)
        params.creation_date = Int64(options.creationDate?.timeIntervalSince1970 ?? 0)
        var err = ErrorBuffer()
        var out: UnsafeMutablePointer<UInt8>?
        var len = 0
        let rc = urlPtrs.withUnsafeBufferPointer { urls in
            tiers.withUnsafeBufferPointer { tierBuf in
                seedPtrs.withUnsafeBufferPointer { seeds in
                    params.tracker_urls = urls.baseAddress
                    params.tracker_tiers = tierBuf.baseAddress
                    params.tracker_count = urls.count
                    params.web_seeds = seeds.baseAddress
                    params.web_seed_count = seeds.count
                    return err.call { nx_create_torrent(&params, &out, &len, $0, $1) }
                }
            }
        }
        guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: "create torrent") }
        return takeBytes(out, len)
    }

    /// Parses .torrent bytes with libtorrent itself (reference implementation for
    /// cross-checking ``TorrentParser``; no session needed).
    public static func libtorrentMetadata(for data: Data) throws -> TorrentMetadataInfo {
        var meta = nx_metadata()
        var err = ErrorBuffer()
        let rc = data.withUnsafeBytes { raw in
            err.call { nx_parse_torrent_bytes(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &meta, $0, $1) }
        }
        defer { nx_metadata_free_fields(&meta) }
        guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: "parse torrent") }
        return MetadataConverter.convert(meta)
    }
}
