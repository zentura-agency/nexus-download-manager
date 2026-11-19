import Foundation

/// High-level state of a torrent as presented to the user.
public enum TorrentState: String, Codable, Sendable, CaseIterable, Hashable {
    case added
    case checkingResumeData
    case checkingFiles
    case downloadingMetadata
    case downloading
    /// All wanted pieces downloaded and verified; not uploading.
    case finished
    /// All wanted pieces downloaded and verified; uploading to peers.
    case seeding
    case paused
    /// Waiting for an active slot (auto-managed queue).
    case queued
    case error

    public var displayName: String {
        switch self {
        case .added: return "Added"
        case .checkingResumeData: return "Checking resume data"
        case .checkingFiles: return "Checking files"
        case .downloadingMetadata: return "Fetching metadata"
        case .downloading: return "Downloading"
        case .finished: return "Completed"
        case .seeding: return "Seeding"
        case .paused: return "Paused"
        case .queued: return "Queued"
        case .error: return "Error"
        }
    }

    public var isComplete: Bool { self == .finished || self == .seeding }
}

/// BitTorrent protocol version of a torrent's metadata.
public enum TorrentProtocolVersion: String, Codable, Sendable, Hashable {
    case v1, v2, hybrid, unknown
}

/// Per-file download priority (maps to libtorrent's 0…7 priorities).
public enum TorrentFilePriority: Int, Codable, Sendable, CaseIterable, Hashable {
    case skip = 0
    case low = 1
    case normal = 4
    case high = 7

    public var displayName: String {
        switch self {
        case .skip: return "Don't download"
        case .low: return "Low"
        case .normal: return "Normal"
        case .high: return "High"
        }
    }
}

/// Bandwidth/queue priority for a torrent.
public enum TorrentPriority: Int, Codable, Sendable, CaseIterable, Hashable {
    case low = 0
    case normal = 1
    case high = 2
    public var displayName: String {
        switch self {
        case .low: return "Low"
        case .normal: return "Normal"
        case .high: return "High"
        }
    }
}

/// How a torrent decides when to stop seeding.
public enum SeedingPolicy: Codable, Sendable, Hashable {
    /// Use the global seeding limits from settings.
    case useGlobal
    /// Seed until the user stops it.
    case unlimited
    /// Stop when either limit is reached (nil = that limit not applied).
    case custom(ratio: Double?, minutes: Int?)
    /// Do not seed at all once download completes.
    case noSeeding
}

/// Persistent record of a torrent.
public struct TorrentItem: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    /// Canonical info-hash used as unique key: v1 SHA-1 hex (40 chars) if present, else v2 SHA-256 hex (64 chars).
    public var infoHash: String
    public var infoHashV1: String?
    public var infoHashV2: String?
    public var name: String
    public var magnetURI: String?
    /// Absolute directory path where torrent content is stored.
    public var savePath: String
    public var state: TorrentState
    public var isPaused: Bool
    public var hasMetadata: Bool
    public var protocolVersion: TorrentProtocolVersion
    public var isPrivate: Bool
    /// Total size of wanted files in bytes.
    public var totalWanted: Int64
    /// Total size of all files in the torrent.
    public var totalSize: Int64
    /// Verified bytes of wanted files.
    public var totalWantedDone: Int64
    public var progress: Double
    /// All-time payload bytes downloaded.
    public var downloadedBytes: Int64
    /// All-time payload bytes uploaded.
    public var uploadedBytes: Int64
    public var pieceCount: Int
    public var pieceLength: Int
    public var comment: String?
    public var createdBy: String?
    public var creationDate: Date?
    public var isSequential: Bool
    /// Bytes/second, 0 = unlimited.
    public var downloadLimit: Int64
    /// Bytes/second, 0 = unlimited.
    public var uploadLimit: Int64
    /// 0 = use global default.
    public var maxConnections: Int
    public var downloadPriority: TorrentPriority
    public var uploadPriority: TorrentPriority
    public var seedingPolicy: SeedingPolicy
    public var categoryID: Int64?
    public var queuePosition: Int
    public var activeSeconds: Int64
    public var seedingSeconds: Int64
    public var errorMessage: String?
    public var addedAt: Date
    public var completedAt: Date?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        infoHash: String,
        infoHashV1: String? = nil,
        infoHashV2: String? = nil,
        name: String,
        magnetURI: String? = nil,
        savePath: String,
        state: TorrentState = .added,
        isPaused: Bool = false,
        hasMetadata: Bool = false,
        protocolVersion: TorrentProtocolVersion = .unknown,
        isPrivate: Bool = false,
        totalWanted: Int64 = 0,
        totalSize: Int64 = 0,
        totalWantedDone: Int64 = 0,
        progress: Double = 0,
        downloadedBytes: Int64 = 0,
        uploadedBytes: Int64 = 0,
        pieceCount: Int = 0,
        pieceLength: Int = 0,
        comment: String? = nil,
        createdBy: String? = nil,
        creationDate: Date? = nil,
        isSequential: Bool = false,
        downloadLimit: Int64 = 0,
        uploadLimit: Int64 = 0,
        maxConnections: Int = 0,
        downloadPriority: TorrentPriority = .normal,
        uploadPriority: TorrentPriority = .normal,
        seedingPolicy: SeedingPolicy = .useGlobal,
        categoryID: Int64? = nil,
        queuePosition: Int = 0,
        activeSeconds: Int64 = 0,
        seedingSeconds: Int64 = 0,
        errorMessage: String? = nil,
        addedAt: Date = Date(),
        completedAt: Date? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.infoHash = infoHash
        self.infoHashV1 = infoHashV1
        self.infoHashV2 = infoHashV2
        self.name = name
        self.magnetURI = magnetURI
        self.savePath = savePath
        self.state = state
        self.isPaused = isPaused
        self.hasMetadata = hasMetadata
        self.protocolVersion = protocolVersion
        self.isPrivate = isPrivate
        self.totalWanted = totalWanted
        self.totalSize = totalSize
        self.totalWantedDone = totalWantedDone
        self.progress = progress
        self.downloadedBytes = downloadedBytes
        self.uploadedBytes = uploadedBytes
        self.pieceCount = pieceCount
        self.pieceLength = pieceLength
        self.comment = comment
        self.createdBy = createdBy
        self.creationDate = creationDate
        self.isSequential = isSequential
        self.downloadLimit = downloadLimit
        self.uploadLimit = uploadLimit
        self.maxConnections = maxConnections
        self.downloadPriority = downloadPriority
        self.uploadPriority = uploadPriority
        self.seedingPolicy = seedingPolicy
        self.categoryID = categoryID
        self.queuePosition = queuePosition
        self.activeSeconds = activeSeconds
        self.seedingSeconds = seedingSeconds
        self.errorMessage = errorMessage
        self.addedAt = addedAt
        self.completedAt = completedAt
        self.updatedAt = updatedAt
    }

    /// Share ratio = uploaded / downloaded (0 when nothing downloaded).
    public var ratio: Double {
        guard downloadedBytes > 0 else { return uploadedBytes > 0 ? Double.infinity : 0 }
        return Double(uploadedBytes) / Double(downloadedBytes)
    }
}

/// One file inside a torrent.
public struct TorrentFileEntry: Codable, Sendable, Hashable, Identifiable {
    public var index: Int
    /// Path relative to the torrent's save path, using "/" separators. Already sanitized.
    public var path: String
    public var size: Int64
    public var priority: TorrentFilePriority
    public var downloadedBytes: Int64
    public var isPadFile: Bool
    public var isSymlink: Bool

    public init(index: Int, path: String, size: Int64, priority: TorrentFilePriority = .normal,
                downloadedBytes: Int64 = 0, isPadFile: Bool = false, isSymlink: Bool = false) {
        self.index = index
        self.path = path
        self.size = size
        self.priority = priority
        self.downloadedBytes = downloadedBytes
        self.isPadFile = isPadFile
        self.isSymlink = isSymlink
    }

    public var id: Int { index }
    public var progress: Double { size > 0 ? min(1, Double(downloadedBytes) / Double(size)) : 1 }
}

/// Connection type to a peer.
public enum PeerConnectionType: String, Codable, Sendable, Hashable {
    case tcp, utp, webSeed, httpSeed, unknown
}

/// Live information about a connected peer.
public struct TorrentPeerInfo: Codable, Sendable, Hashable, Identifiable {
    public var ip: String
    public var port: Int
    public var client: String
    public var connectionType: PeerConnectionType
    public var isSeed: Bool
    public var isEncrypted: Bool
    public var isIncoming: Bool
    /// libtorrent-style flag summary (e.g. "D U I E").
    public var flags: String
    /// Peer source summary (tracker, dht, pex, lsd).
    public var source: String
    public var progress: Double
    public var downloadRate: Int64
    public var uploadRate: Int64
    public var totalDownloaded: Int64
    public var totalUploaded: Int64

    public init(ip: String, port: Int, client: String, connectionType: PeerConnectionType, isSeed: Bool,
                isEncrypted: Bool, isIncoming: Bool, flags: String, source: String, progress: Double,
                downloadRate: Int64, uploadRate: Int64, totalDownloaded: Int64, totalUploaded: Int64) {
        self.ip = ip
        self.port = port
        self.client = client
        self.connectionType = connectionType
        self.isSeed = isSeed
        self.isEncrypted = isEncrypted
        self.isIncoming = isIncoming
        self.flags = flags
        self.source = source
        self.progress = progress
        self.downloadRate = downloadRate
        self.uploadRate = uploadRate
        self.totalDownloaded = totalDownloaded
        self.totalUploaded = totalUploaded
    }

    public var id: String { "\(ip):\(port)" }
}

public enum TrackerStatus: String, Codable, Sendable, Hashable {
    case notContacted, updating, working, error, disabled
}

/// Tracker of a torrent with announce status.
public struct TorrentTrackerInfo: Codable, Sendable, Hashable, Identifiable {
    public var url: String
    public var tier: Int
    public var status: TrackerStatus
    public var message: String?
    public var seeds: Int?
    public var peers: Int?
    public var downloaded: Int?
    public var nextAnnounce: Date?
    public var lastAnnounce: Date?

    public init(url: String, tier: Int, status: TrackerStatus = .notContacted, message: String? = nil,
                seeds: Int? = nil, peers: Int? = nil, downloaded: Int? = nil,
                nextAnnounce: Date? = nil, lastAnnounce: Date? = nil) {
        self.url = url
        self.tier = tier
        self.status = status
        self.message = message
        self.seeds = seeds
        self.peers = peers
        self.downloaded = downloaded
        self.nextAnnounce = nextAnnounce
        self.lastAnnounce = lastAnnounce
    }

    public var id: String { "\(tier)|\(url)" }
}

/// Piece completion bitmap for the Pieces tab.
public struct TorrentPieceMap: Codable, Sendable, Hashable {
    public var pieceCount: Int
    /// One bit per piece, MSB-first within each byte (BitTorrent bitfield layout).
    public var have: Data
    /// Indices of pieces currently being downloaded.
    public var downloading: [Int]
    /// Optional availability (number of peers having each piece); empty when unknown.
    public var availability: [Int]

    public init(pieceCount: Int, have: Data, downloading: [Int] = [], availability: [Int] = []) {
        self.pieceCount = pieceCount
        self.have = have
        self.downloading = downloading
        self.availability = availability
    }

    public func hasPiece(_ index: Int) -> Bool {
        guard index >= 0, index < pieceCount else { return false }
        let byte = index / 8
        guard byte < have.count else { return false }
        return (have[have.startIndex + byte] & (0x80 >> UInt8(index % 8))) != 0
    }

    public var completedCount: Int {
        (0..<pieceCount).reduce(0) { $0 + (hasPiece($1) ? 1 : 0) }
    }
}

/// Live statistics for one torrent (emitted ~1 Hz while the session runs).
public struct TorrentRuntimeStats: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var state: TorrentState
    public var progress: Double
    public var downloadRate: Int64
    public var uploadRate: Int64
    public var connectedPeers: Int
    public var connectedSeeds: Int
    /// Seeders/leechers reported by trackers (scrape), -1 when unknown.
    public var totalSeeds: Int
    public var totalPeers: Int
    public var totalWanted: Int64
    public var totalWantedDone: Int64
    public var allTimeDownload: Int64
    public var allTimeUpload: Int64
    public var sessionDownload: Int64
    public var sessionUpload: Int64
    public var eta: TimeInterval?
    public var distributedCopies: Double
    public var activeSeconds: Int64
    public var seedingSeconds: Int64
    public var errorMessage: String?

    public init(id: UUID, state: TorrentState, progress: Double, downloadRate: Int64, uploadRate: Int64,
                connectedPeers: Int, connectedSeeds: Int, totalSeeds: Int, totalPeers: Int,
                totalWanted: Int64, totalWantedDone: Int64, allTimeDownload: Int64, allTimeUpload: Int64,
                sessionDownload: Int64, sessionUpload: Int64, eta: TimeInterval?, distributedCopies: Double,
                activeSeconds: Int64, seedingSeconds: Int64, errorMessage: String?) {
        self.id = id
        self.state = state
        self.progress = progress
        self.downloadRate = downloadRate
        self.uploadRate = uploadRate
        self.connectedPeers = connectedPeers
        self.connectedSeeds = connectedSeeds
        self.totalSeeds = totalSeeds
        self.totalPeers = totalPeers
        self.totalWanted = totalWanted
        self.totalWantedDone = totalWantedDone
        self.allTimeDownload = allTimeDownload
        self.allTimeUpload = allTimeUpload
        self.sessionDownload = sessionDownload
        self.sessionUpload = sessionUpload
        self.eta = eta
        self.distributedCopies = distributedCopies
        self.activeSeconds = activeSeconds
        self.seedingSeconds = seedingSeconds
        self.errorMessage = errorMessage
    }

    public var ratio: Double {
        guard allTimeDownload > 0 else { return 0 }
        return Double(allTimeUpload) / Double(allTimeDownload)
    }
}

/// Session-wide statistics.
public struct TorrentSessionStats: Sendable, Hashable {
    public var downloadRate: Int64
    public var uploadRate: Int64
    public var dhtNodes: Int
    public var connectedPeers: Int
    public var listenPort: Int?
    public var isListening: Bool
    public init(downloadRate: Int64 = 0, uploadRate: Int64 = 0, dhtNodes: Int = 0, connectedPeers: Int = 0,
                listenPort: Int? = nil, isListening: Bool = false) {
        self.downloadRate = downloadRate
        self.uploadRate = uploadRate
        self.dhtNodes = dhtNodes
        self.connectedPeers = connectedPeers
        self.listenPort = listenPort
        self.isListening = isListening
    }
}

/// Parsed .torrent metadata used for preview before adding (and after magnet metadata arrives).
public struct TorrentMetadataInfo: Codable, Sendable, Hashable {
    public var name: String
    public var infoHashV1: String?
    public var infoHashV2: String?
    public var protocolVersion: TorrentProtocolVersion
    public var totalSize: Int64
    public var pieceLength: Int
    public var pieceCount: Int
    public var files: [TorrentFileEntry]
    public var isPrivate: Bool
    /// Announce tiers.
    public var trackers: [[String]]
    public var webSeeds: [String]
    public var comment: String?
    public var createdBy: String?
    public var creationDate: Date?

    public init(name: String, infoHashV1: String?, infoHashV2: String?, protocolVersion: TorrentProtocolVersion,
                totalSize: Int64, pieceLength: Int, pieceCount: Int, files: [TorrentFileEntry], isPrivate: Bool,
                trackers: [[String]], webSeeds: [String], comment: String?, createdBy: String?, creationDate: Date?) {
        self.name = name
        self.infoHashV1 = infoHashV1
        self.infoHashV2 = infoHashV2
        self.protocolVersion = protocolVersion
        self.totalSize = totalSize
        self.pieceLength = pieceLength
        self.pieceCount = pieceCount
        self.files = files
        self.isPrivate = isPrivate
        self.trackers = trackers
        self.webSeeds = webSeeds
        self.comment = comment
        self.createdBy = createdBy
        self.creationDate = creationDate
    }

    /// Canonical info-hash (v1 preferred) — matches ``TorrentItem/infoHash``.
    public var canonicalInfoHash: String? { infoHashV1 ?? infoHashV2 }
}

/// Parsed magnet URI (BEP 9 / BEP 53 / v2 `btmh`).
public struct MagnetLink: Codable, Sendable, Hashable {
    /// Lowercase hex SHA-1 info-hash (40 chars) from `xt=urn:btih:` (hex or base32).
    public var infoHashV1: String?
    /// Lowercase hex SHA-256 info-hash (64 chars) from `xt=urn:btmh:1220…`.
    public var infoHashV2: String?
    public var displayName: String?
    public var trackers: [String]
    public var webSeeds: [String]
    public var exactLength: Int64?
    /// BEP 53 `so=` file indices to select.
    public var selectOnly: [Int]?
    /// `x.pe=` peer addresses (host:port).
    public var peers: [String]
    /// Original URI string.
    public var uri: String

    public init(infoHashV1: String?, infoHashV2: String?, displayName: String?, trackers: [String],
                webSeeds: [String], exactLength: Int64?, selectOnly: [Int]?, peers: [String], uri: String) {
        self.infoHashV1 = infoHashV1
        self.infoHashV2 = infoHashV2
        self.displayName = displayName
        self.trackers = trackers
        self.webSeeds = webSeeds
        self.exactLength = exactLength
        self.selectOnly = selectOnly
        self.peers = peers
        self.uri = uri
    }

    public var canonicalInfoHash: String? { infoHashV1 ?? infoHashV2 }
}

/// Source for adding a torrent.
public enum TorrentSource: Sendable, Hashable {
    case magnet(String)
    /// Raw bytes of a .torrent file.
    case torrentFile(Data)
}

/// Parameters for adding a torrent.
public struct AddTorrentRequest: Sendable, Hashable {
    public var source: TorrentSource
    public var savePath: String?
    /// File priorities by file index (only for metadata known at add time).
    public var filePriorities: [Int: TorrentFilePriority]
    public var startPaused: Bool
    public var sequential: Bool
    /// For magnets: fetch metadata but do not download any file until the user selects files.
    public var selectFilesAfterMetadata: Bool
    public var categoryID: Int64?
    public var downloadLimit: Int64
    public var uploadLimit: Int64
    public var seedingPolicy: SeedingPolicy

    public init(source: TorrentSource, savePath: String? = nil, filePriorities: [Int: TorrentFilePriority] = [:],
                startPaused: Bool = false, sequential: Bool = false, selectFilesAfterMetadata: Bool = false,
                categoryID: Int64? = nil, downloadLimit: Int64 = 0, uploadLimit: Int64 = 0,
                seedingPolicy: SeedingPolicy = .useGlobal) {
        self.source = source
        self.savePath = savePath
        self.filePriorities = filePriorities
        self.startPaused = startPaused
        self.sequential = sequential
        self.selectFilesAfterMetadata = selectFilesAfterMetadata
        self.categoryID = categoryID
        self.downloadLimit = downloadLimit
        self.uploadLimit = uploadLimit
        self.seedingPolicy = seedingPolicy
    }
}

/// Events published by the torrent engine.
public enum TorrentEvent: Sendable {
    case added(TorrentItem)
    /// Persistent state changed (state, metadata, limits, name, …).
    case updated(TorrentItem)
    /// Batched live stats (~1 Hz).
    case stats([TorrentRuntimeStats])
    case sessionStats(TorrentSessionStats)
    case metadataReceived(UUID, TorrentMetadataInfo)
    case finished(UUID)
    case removed(UUID)
    case error(UUID?, String)
}
