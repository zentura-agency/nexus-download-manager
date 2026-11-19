import Foundation
import NexusCore

/// In-memory ``TorrentRepository`` fake (unique info-hash like the SQLite schema).
actor InMemoryTorrentRepository: TorrentRepository {
    private(set) var items: [UUID: TorrentItem] = [:]
    private var files: [UUID: [TorrentFileEntry]] = [:]
    private var trackers: [UUID: [TorrentTrackerInfo]] = [:]
    private var peers: [UUID: [StoredPeer]] = [:]
    private var pieceMaps: [UUID: TorrentPieceMap] = [:]
    private var blobs: [UUID: TorrentBlobReference] = [:]
    private(set) var saveStatsCalls = 0

    func insert(_ item: TorrentItem) async throws {
        if items[item.id] != nil || items.values.contains(where: { $0.infoHash == item.infoHash }) {
            throw NexusError.duplicate(item.infoHash)
        }
        items[item.id] = item
    }

    func update(_ item: TorrentItem) async throws {
        guard items[item.id] != nil else { throw NexusError.notFound(item.id.uuidString) }
        items[item.id] = item
    }

    func fetch(id: UUID) async throws -> TorrentItem? { items[id] }
    func fetch(infoHash: String) async throws -> TorrentItem? { items.values.first { $0.infoHash == infoHash } }
    func fetchAll() async throws -> [TorrentItem] { items.values.sorted { $0.addedAt < $1.addedAt } }

    func delete(id: UUID) async throws {
        items.removeValue(forKey: id)
        files.removeValue(forKey: id)
        trackers.removeValue(forKey: id)
        peers.removeValue(forKey: id)
        pieceMaps.removeValue(forKey: id)
        blobs.removeValue(forKey: id)
    }

    func replaceFiles(_ files: [TorrentFileEntry], for torrentID: UUID) async throws { self.files[torrentID] = files }
    func fetchFiles(for torrentID: UUID) async throws -> [TorrentFileEntry] { files[torrentID] ?? [] }
    func replaceTrackers(_ trackers: [TorrentTrackerInfo], for torrentID: UUID) async throws { self.trackers[torrentID] = trackers }
    func fetchTrackers(for torrentID: UUID) async throws -> [TorrentTrackerInfo] { trackers[torrentID] ?? [] }
    func replacePeers(_ peers: [StoredPeer], for torrentID: UUID) async throws { self.peers[torrentID] = peers }
    func fetchPeers(for torrentID: UUID) async throws -> [StoredPeer] { peers[torrentID] ?? [] }
    func savePieceMap(_ map: TorrentPieceMap, for torrentID: UUID) async throws { pieceMaps[torrentID] = map }
    func fetchPieceMap(for torrentID: UUID) async throws -> TorrentPieceMap? { pieceMaps[torrentID] }
    func saveBlobReference(_ ref: TorrentBlobReference) async throws { blobs[ref.torrentID] = ref }
    func fetchBlobReference(for torrentID: UUID) async throws -> TorrentBlobReference? { blobs[torrentID] }

    func saveStats(_ items: [TorrentItem]) async throws {
        saveStatsCalls += 1
        for item in items where self.items[item.id] != nil { self.items[item.id] = item }
    }
}

/// In-memory ``HistoryRepository`` fake.
actor InMemoryHistoryRepository: HistoryRepository {
    private(set) var entries: [HistoryEntry] = []
    private var nextID: Int64 = 1

    func append(_ entry: HistoryEntry) async throws {
        var e = entry
        e.id = nextID
        nextID += 1
        entries.append(e)
    }

    func fetchRecent(limit: Int) async throws -> [HistoryEntry] { Array(entries.reversed().prefix(limit)) }
    func fetch(downloadID: UUID) async throws -> [HistoryEntry] { entries.filter { $0.downloadID == downloadID } }
    func fetch(torrentID: UUID) async throws -> [HistoryEntry] { entries.filter { $0.torrentID == torrentID } }
    func purge(olderThan date: Date) async throws { entries.removeAll { $0.createdAt < date } }
    func clear() async throws { entries.removeAll() }
    func delete(ids: [Int64]) async throws { entries.removeAll { ids.contains($0.id) } }

    func completionStats() async throws -> (count: Int, bytes: Int64) {
        let done = entries.filter { $0.kind == .completed }
        return (done.count, done.reduce(0) { $0 + ($1.bytes ?? 0) })
    }

    func dailyCompletedBytes(days: Int) async throws -> [(day: Date, bytes: Int64)] { [] }
}
