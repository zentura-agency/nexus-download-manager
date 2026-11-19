import Foundation
import NexusCore

extension TorrentManager {
    public func allTorrents() async -> [TorrentItem] {
        items.values.sorted { $0.addedAt < $1.addedAt }
    }

    public func torrent(_ id: UUID) async -> TorrentItem? {
        items[id]
    }

    /// Live file list (progress from libtorrent); falls back to the persisted list.
    public func files(_ id: UUID) async throws -> [TorrentFileEntry] {
        let item = try requireItem(id)
        if let s = session, let files = s.files(item.infoHash) { return files.map(\.entry) }
        return try await repository.fetchFiles(for: id)
    }

    /// Connected peers. IPs are masked when the privacy setting hides peer addresses.
    public func peers(_ id: UUID) async throws -> [TorrentPeerInfo] {
        let item = try requireItem(id)
        guard let s = session else { return [] }
        let show = await settingsService.current.privacy.showPeerIPAddresses
        return PeerManager.convert(s.peers(item.infoHash), maskAddresses: !show)
    }

    public func trackers(_ id: UUID) async throws -> [TorrentTrackerInfo] {
        let item = try requireItem(id)
        if let s = session, let rows = s.trackers(item.infoHash) {
            return announce.convert(rows, infoHash: item.infoHash)
        }
        return try await repository.fetchTrackers(for: id)
    }

    public func pieces(_ id: UUID) async throws -> TorrentPieceMap {
        let item = try requireItem(id)
        if let s = session, let map = s.pieces(item.infoHash) { return map }
        if let stored = try await repository.fetchPieceMap(for: id) { return stored }
        return TorrentPieceMap(pieceCount: item.pieceCount, have: Data(count: (item.pieceCount + 7) / 8))
    }

    public func metadata(_ id: UUID) async -> TorrentMetadataInfo? {
        guard let item = items[id] else { return nil }
        if let cached = metadataCache[id] { return cached }
        if let s = session, let meta = s.metadata(item.infoHash) {
            metadataCache[id] = meta
            return meta
        }
        if let url = try? storage.metadataURL(for: item.infoHash), let data = storage.read(url),
           let meta = try? TorrentParser.parse(data) {
            metadataCache[id] = meta
            return meta
        }
        return nil
    }

    public func sessionStats() async -> TorrentSessionStats {
        guard let s = session else { return TorrentSessionStats() }
        var stats = cachedSessionStats
        let listen = s.listenInfo()
        stats.isListening = listen.isListening
        stats.listenPort = listen.port > 0 ? listen.port : nil
        return stats
    }
}
