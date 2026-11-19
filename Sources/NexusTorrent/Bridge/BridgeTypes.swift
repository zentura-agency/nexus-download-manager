import CLibtorrentBridge
import Foundation
import NexusCore

/// Swift copies of the C bridge structs. All values are owned Swift data (the C memory is
/// freed immediately after conversion).

struct BridgeAddResult: Sendable, Hashable {
    var infoHash: String
    var infoHashV1: String?
    var infoHashV2: String?
}

struct BridgeStatus: Sendable, Hashable {
    var infoHash: String
    var state: Int
    var isPaused: Bool
    var isAutoManaged: Bool
    var isSequential: Bool
    var hasMetadata: Bool
    var isSeeding: Bool
    var isFinished: Bool
    var needSaveResume: Bool
    var isPrivate: Bool
    var hasError: Bool
    var progress: Double
    var downloadRate: Int64
    var uploadRate: Int64
    var numPeers: Int
    var numSeeds: Int
    var listPeers: Int
    var listSeeds: Int
    var numComplete: Int
    var numIncomplete: Int
    var totalWanted: Int64
    var totalWantedDone: Int64
    var totalDone: Int64
    var totalSize: Int64
    var allTimeDownload: Int64
    var allTimeUpload: Int64
    var totalPayloadDownload: Int64
    var totalPayloadUpload: Int64
    var activeDuration: Int64
    var finishedDuration: Int64
    var seedingDuration: Int64
    var distributedCopies: Double
    var queuePosition: Int
    var pieceLength: Int
    var numPieces: Int
    var maxConnections: Int
    var maxUploads: Int
    var addedTime: Int64
    var completedTime: Int64
    var name: String
    var savePath: String
    var error: String

    init(_ s: nx_torrent_status) {
        infoHash = cTupleString(s.info_hash)
        state = Int(s.state)
        isPaused = s.is_paused != 0
        isAutoManaged = s.is_auto_managed != 0
        isSequential = s.is_sequential != 0
        hasMetadata = s.has_metadata != 0
        isSeeding = s.is_seeding != 0
        isFinished = s.is_finished != 0
        needSaveResume = s.need_save_resume != 0
        isPrivate = s.is_private != 0
        hasError = s.has_error != 0
        progress = s.progress
        downloadRate = s.download_rate
        uploadRate = s.upload_rate
        numPeers = Int(s.num_peers)
        numSeeds = Int(s.num_seeds)
        listPeers = Int(s.list_peers)
        listSeeds = Int(s.list_seeds)
        numComplete = Int(s.num_complete)
        numIncomplete = Int(s.num_incomplete)
        totalWanted = s.total_wanted
        totalWantedDone = s.total_wanted_done
        totalDone = s.total_done
        totalSize = s.total_size
        allTimeDownload = s.all_time_download
        allTimeUpload = s.all_time_upload
        totalPayloadDownload = s.total_payload_download
        totalPayloadUpload = s.total_payload_upload
        activeDuration = s.active_duration
        finishedDuration = s.finished_duration
        seedingDuration = s.seeding_duration
        distributedCopies = s.distributed_copies
        queuePosition = Int(s.queue_position)
        pieceLength = Int(s.piece_length)
        numPieces = Int(s.num_pieces)
        maxConnections = Int(s.max_connections)
        maxUploads = Int(s.max_uploads)
        addedTime = s.added_time
        completedTime = s.completed_time
        name = cString(s.name)
        savePath = cString(s.save_path)
        error = cString(s.error)
    }
}

struct BridgeFile: Sendable, Hashable {
    var index: Int
    var path: String
    var size: Int64
    var offset: Int64
    var priority: Int
    var downloaded: Int64
    var isPad: Bool
    var isSymlink: Bool

    init(index: Int, _ f: nx_file_info) {
        self.index = index
        path = cString(f.path)
        size = f.size
        offset = f.offset
        priority = Int(f.priority)
        downloaded = f.downloaded
        isPad = f.is_pad != 0
        isSymlink = f.is_symlink != 0
    }

    /// Maps libtorrent's 0…7 priority onto the four user-facing levels.
    var filePriority: TorrentFilePriority {
        switch priority {
        case ...0: return .skip
        case 1...3: return .low
        case 4...6: return .normal
        default: return .high
        }
    }

    var entry: TorrentFileEntry {
        TorrentFileEntry(index: index, path: path, size: size, priority: isPad ? .skip : filePriority,
                         downloadedBytes: min(downloaded, size), isPadFile: isPad, isSymlink: isSymlink)
    }
}

struct BridgePeer: Sendable, Hashable {
    var ip: String
    var port: Int
    var client: String
    var flags: String
    var source: Int32
    var connectionType: Int32
    var isEncrypted: Bool
    var isIncoming: Bool
    var isSeed: Bool
    var progress: Double
    var downloadRate: Int64
    var uploadRate: Int64
    var totalDownload: Int64
    var totalUpload: Int64

    init(_ p: nx_peer_info) {
        ip = cString(p.ip)
        port = Int(p.port)
        client = cString(p.client)
        flags = cString(p.flags)
        source = p.source
        connectionType = p.connection_type
        isEncrypted = p.is_encrypted != 0
        isIncoming = p.is_incoming != 0
        isSeed = p.is_seed != 0
        progress = p.progress
        downloadRate = p.download_rate
        uploadRate = p.upload_rate
        totalDownload = p.total_download
        totalUpload = p.total_upload
    }
}

struct BridgeTracker: Sendable, Hashable {
    var url: String
    var tier: Int
    var status: Int32
    var message: String
    var scrapeComplete: Int
    var scrapeIncomplete: Int
    var scrapeDownloaded: Int
    var nextAnnounce: Int64
    var fails: Int

    init(_ t: nx_tracker_info) {
        url = cString(t.url)
        tier = Int(t.tier)
        status = t.status
        message = cString(t.message)
        scrapeComplete = Int(t.scrape_complete)
        scrapeIncomplete = Int(t.scrape_incomplete)
        scrapeDownloaded = Int(t.scrape_downloaded)
        nextAnnounce = t.next_announce
        fails = Int(t.fails)
    }
}

/// Alert kinds forwarded by the bridge (raw values match `nx_alert_type`).
enum BridgeAlertKind: Int32, Sendable {
    case metadataReceived = 1
    case torrentFinished = 2
    case stateChanged = 3
    case saveResumeData = 4
    case saveResumeDataFailed = 5
    case torrentError = 6
    case fileError = 7
    case trackerError = 8
    case trackerWarning = 9
    case trackerReply = 10
    case listenSucceeded = 11
    case listenFailed = 12
    case torrentRemoved = 13
    case torrentDeleted = 14
    case torrentDeleteFailed = 15
    case addTorrentFailed = 16
    case hashFailed = 17
    case performanceWarning = 18
    case dhtBootstrap = 19
    case torrentPaused = 20
    case torrentResumed = 21
    case torrentChecked = 22
    case sessionStats = 23
    case trackerAnnounce = 24
}

struct BridgeAlert: Sendable {
    var kind: BridgeAlertKind
    /// Canonical info-hash; nil for session-level alerts.
    var infoHash: String?
    var message: String
    var stringValue: String?
    var intValue: Int
    var intValue2: Int
    var data: Data?

    init?(_ a: nx_alert) {
        guard let kind = BridgeAlertKind(rawValue: a.type) else { return nil }
        self.kind = kind
        let hash = cTupleString(a.info_hash)
        infoHash = hash.isEmpty ? nil : hash
        message = cString(a.message)
        stringValue = a.str_value.map { String(cString: $0) }
        intValue = Int(a.int_value)
        intValue2 = Int(a.int_value2)
        if let bytes = a.data, a.data_len > 0 {
            data = Data(bytes: bytes, count: a.data_len)
        } else {
            data = nil
        }
    }
}

/// Converts a NUL-terminated C string pointer (NULL -> "").
func cString(_ p: UnsafeMutablePointer<CChar>?) -> String {
    guard let p else { return "" }
    return String(cString: p)
}

/// Converts a fixed-size C char array (imported as a tuple) into a String, stopping at NUL.
func cTupleString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        let bytes = raw.prefix(while: { $0 != 0 })
        return String(decoding: bytes, as: UTF8.self)
    }
}
