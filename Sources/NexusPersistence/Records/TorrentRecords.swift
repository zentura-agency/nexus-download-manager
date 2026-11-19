import Foundation
import GRDB
import NexusCore

/// `torrents` row <-> ``TorrentItem``.
struct TorrentRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.torrents
    var item: TorrentItem

    init(_ item: TorrentItem) { self.item = item }

    init(row: Row) throws {
        let t = Self.databaseTableName
        item = TorrentItem(
            id: try row.uuid("id", table: t),
            infoHash: try row.value("info_hash"),
            infoHashV1: try row.value("info_hash_v1"),
            infoHashV2: try row.value("info_hash_v2"),
            name: try row.value("name"),
            magnetURI: try row.value("magnet_uri"),
            savePath: try row.value("save_path"),
            state: try row.enumValue(TorrentState.self, "state", table: t),
            isPaused: try row.value("is_paused"),
            hasMetadata: try row.value("has_metadata"),
            protocolVersion: try row.enumValue(TorrentProtocolVersion.self, "protocol_version", table: t),
            isPrivate: try row.value("is_private"),
            totalWanted: try row.value("total_wanted"),
            totalSize: try row.value("total_size"),
            totalWantedDone: try row.value("total_wanted_done"),
            progress: try row.value("progress"),
            downloadedBytes: try row.value("downloaded_bytes"),
            uploadedBytes: try row.value("uploaded_bytes"),
            pieceCount: try row.value("piece_count"),
            pieceLength: try row.value("piece_length"),
            comment: try row.value("comment"),
            createdBy: try row.value("created_by"),
            creationDate: try row.optionalDate("creation_date"),
            isSequential: try row.value("is_sequential"),
            downloadLimit: try row.value("download_limit"),
            uploadLimit: try row.value("upload_limit"),
            maxConnections: try row.value("max_connections"),
            downloadPriority: try row.enumValue(TorrentPriority.self, "download_priority", table: t),
            uploadPriority: try row.enumValue(TorrentPriority.self, "upload_priority", table: t),
            seedingPolicy: try SeedingPolicyDTO.decode(try row.value("seeding_policy")),
            categoryID: try row.value("category_id"),
            queuePosition: try row.value("queue_position"),
            activeSeconds: try row.value("active_seconds"),
            seedingSeconds: try row.value("seeding_seconds"),
            errorMessage: try row.value("error_message"),
            addedAt: try row.date("added_at"),
            completedAt: try row.optionalDate("completed_at"),
            updatedAt: try row.date("updated_at")
        )
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = item.id.uuidString
        container["info_hash"] = item.infoHash
        container["info_hash_v1"] = item.infoHashV1
        container["info_hash_v2"] = item.infoHashV2
        container["name"] = item.name
        container["magnet_uri"] = item.magnetURI
        container["save_path"] = item.savePath
        container["state"] = item.state.rawValue
        container["is_paused"] = item.isPaused
        container["has_metadata"] = item.hasMetadata
        container["protocol_version"] = item.protocolVersion.rawValue
        container["is_private"] = item.isPrivate
        container["total_wanted"] = item.totalWanted
        container["total_size"] = item.totalSize
        container["total_wanted_done"] = item.totalWantedDone
        container["progress"] = item.progress
        container["downloaded_bytes"] = item.downloadedBytes
        container["uploaded_bytes"] = item.uploadedBytes
        container["piece_count"] = item.pieceCount
        container["piece_length"] = item.pieceLength
        container["comment"] = item.comment
        container["created_by"] = item.createdBy
        container["creation_date"] = DBValue.optionalDate(item.creationDate)
        container["is_sequential"] = item.isSequential
        container["download_limit"] = item.downloadLimit
        container["upload_limit"] = item.uploadLimit
        container["max_connections"] = item.maxConnections
        container["download_priority"] = item.downloadPriority.rawValue
        container["upload_priority"] = item.uploadPriority.rawValue
        container["seeding_policy"] = try SeedingPolicyDTO.encode(item.seedingPolicy)
        container["category_id"] = item.categoryID
        container["queue_position"] = item.queuePosition
        container["active_seconds"] = item.activeSeconds
        container["seeding_seconds"] = item.seedingSeconds
        container["error_message"] = item.errorMessage
        container["added_at"] = DBValue.date(item.addedAt)
        container["completed_at"] = DBValue.optionalDate(item.completedAt)
        container["updated_at"] = DBValue.date(item.updatedAt)
    }
}

/// `torrent_files` row <-> ``TorrentFileEntry``.
struct TorrentFileRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.torrentFiles
    var torrentID: UUID
    var file: TorrentFileEntry

    init(torrentID: UUID, file: TorrentFileEntry) {
        self.torrentID = torrentID
        self.file = file
    }

    init(row: Row) throws {
        let t = Self.databaseTableName
        torrentID = try row.uuid("torrent_id", table: t)
        file = TorrentFileEntry(
            index: try row.value("file_index"),
            path: try row.value("path"),
            size: try row.value("size"),
            priority: try row.enumValue(TorrentFilePriority.self, "priority", table: t),
            downloadedBytes: try row.value("downloaded_bytes"),
            isPadFile: try row.value("is_pad_file"),
            isSymlink: try row.value("is_symlink"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["torrent_id"] = torrentID.uuidString
        container["file_index"] = file.index
        container["path"] = file.path
        container["size"] = file.size
        container["priority"] = file.priority.rawValue
        container["downloaded_bytes"] = file.downloadedBytes
        container["is_pad_file"] = file.isPadFile
        container["is_symlink"] = file.isSymlink
    }
}

/// `torrent_trackers` row <-> ``TorrentTrackerInfo`` (ordered by `position`).
struct TorrentTrackerRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.torrentTrackers
    var torrentID: UUID
    var position: Int
    var tracker: TorrentTrackerInfo

    init(torrentID: UUID, position: Int, tracker: TorrentTrackerInfo) {
        self.torrentID = torrentID
        self.position = position
        self.tracker = tracker
    }

    init(row: Row) throws {
        let t = Self.databaseTableName
        torrentID = try row.uuid("torrent_id", table: t)
        position = try row.value("position")
        tracker = TorrentTrackerInfo(
            url: try row.value("url"),
            tier: try row.value("tier"),
            status: try row.enumValue(TrackerStatus.self, "status", table: t),
            message: try row.value("message"),
            seeds: try row.value("seeds"),
            peers: try row.value("peers"),
            downloaded: try row.value("downloaded"),
            nextAnnounce: try row.optionalDate("next_announce"),
            lastAnnounce: try row.optionalDate("last_announce"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["torrent_id"] = torrentID.uuidString
        container["position"] = position
        container["url"] = tracker.url
        container["tier"] = tracker.tier
        container["status"] = tracker.status.rawValue
        container["message"] = tracker.message
        container["seeds"] = tracker.seeds
        container["peers"] = tracker.peers
        container["downloaded"] = tracker.downloaded
        container["next_announce"] = DBValue.optionalDate(tracker.nextAnnounce)
        container["last_announce"] = DBValue.optionalDate(tracker.lastAnnounce)
    }
}

/// `torrent_peers` row <-> ``StoredPeer``.
struct TorrentPeerRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.torrentPeers
    var torrentID: UUID
    var peer: StoredPeer

    init(torrentID: UUID, peer: StoredPeer) {
        self.torrentID = torrentID
        self.peer = peer
    }

    init(row: Row) throws {
        torrentID = try row.uuid("torrent_id", table: Self.databaseTableName)
        peer = StoredPeer(ip: try row.value("ip"), port: try row.value("port"),
                          client: try row.value("client"), lastSeenAt: try row.date("last_seen_at"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["torrent_id"] = torrentID.uuidString
        container["ip"] = peer.ip
        container["port"] = peer.port
        container["client"] = peer.client
        container["last_seen_at"] = DBValue.date(peer.lastSeenAt)
    }
}

/// `torrent_piece_states` row <-> ``TorrentPieceMap`` (bitfield BLOB + JSON arrays).
struct TorrentPieceStateRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.torrentPieceStates
    var torrentID: UUID
    var map: TorrentPieceMap
    var updatedAt: Date

    init(torrentID: UUID, map: TorrentPieceMap, updatedAt: Date = Date()) {
        self.torrentID = torrentID
        self.map = map
        self.updatedAt = updatedAt
    }

    init(row: Row) throws {
        let t = Self.databaseTableName
        torrentID = try row.uuid("torrent_id", table: t)
        map = TorrentPieceMap(
            pieceCount: try row.value("piece_count"),
            have: try row.value("have"),
            downloading: try row.json([Int].self, "downloading", table: t),
            availability: try row.json([Int].self, "availability", table: t))
        updatedAt = try row.date("updated_at")
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["torrent_id"] = torrentID.uuidString
        container["piece_count"] = map.pieceCount
        container["have"] = map.have
        container["downloading"] = try DBValue.json(map.downloading)
        container["availability"] = try DBValue.json(map.availability)
        container["updated_at"] = DBValue.date(updatedAt)
    }
}

/// `torrent_resume_data` row <-> ``TorrentBlobReference``.
struct TorrentResumeDataRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = DatabaseSchema.Table.torrentResumeData
    var reference: TorrentBlobReference

    init(_ reference: TorrentBlobReference) { self.reference = reference }

    init(row: Row) throws {
        reference = TorrentBlobReference(
            torrentID: try row.uuid("torrent_id", table: Self.databaseTableName),
            metadataPath: try row.value("metadata_path"),
            resumeDataPath: try row.value("resume_data_path"),
            resumeDataSize: try row.value("resume_data_size"),
            updatedAt: try row.date("updated_at"))
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["torrent_id"] = reference.torrentID.uuidString
        container["metadata_path"] = reference.metadataPath
        container["resume_data_path"] = reference.resumeDataPath
        container["resume_data_size"] = reference.resumeDataSize
        container["updated_at"] = DBValue.date(reference.updatedAt)
    }
}
