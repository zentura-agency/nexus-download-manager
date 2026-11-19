import Foundation
import NexusCore

extension TorrentManager {
    /// Manual pause: clears auto-management so the queue does not restart it.
    public func pause(_ id: UUID) async throws {
        try await pauseTorrent(id, reason: nil)
    }

    /// Resumes and re-enables auto-management (queue limits apply again).
    public func resume(_ id: UUID) async throws {
        let s = try requireSession()
        var item = try requireItem(id)
        try s.resume(item.infoHash)
        if item.state.isComplete || item.completedAt != nil {
            // The user explicitly wants to keep seeding: stop enforcing the limit that paused it.
            if let st = s.status(item.infoHash), case .stop = seedingDecision(item, st) { seedLimitOverrides.insert(id) }
        }
        item.isPaused = false
        item.errorMessage = nil
        if let st = s.status(item.infoHash) { item.state = TorrentStateMapper.state(for: st) }
        await persistAndPublish(item)
        await recordHistory(.resumed, item)
    }

    /// Stop = pause and exclude from automatic queue management until resumed.
    public func stop(_ id: UUID) async throws {
        try await pauseTorrent(id, reason: nil)
    }

    func pauseTorrent(_ id: UUID, reason: String?) async throws {
        let s = try requireSession()
        var item = try requireItem(id)
        try s.pause(item.infoHash)
        item.isPaused = true
        item.state = .paused
        await persistAndPublish(item)
        resume.request(item.infoHash, session: s)
        await recordHistory(.paused, item, detail: reason)
    }

    public func remove(_ id: UUID, deleteFiles: Bool) async throws {
        let item = try requireItem(id)
        if let s = session {
            do {
                try s.remove(item.infoHash, deleteFiles: deleteFiles)
            } catch NexusError.notFound {
                // Not in the session (e.g. failed restore) — still remove the record.
            }
        }
        storage.removeBlobs(for: item.infoHash)
        items.removeValue(forKey: id)
        idByHash = idByHash.filter { $0.value != id }
        metadataCache.removeValue(forKey: id)
        knownPeers.removeValue(forKey: id)
        seedLimitOverrides.remove(id)
        dirtyStats.remove(id)
        resume.forget(item.infoHash)
        announce.forget(item.infoHash)
        pieceManager.forget(id)
        do {
            try await repository.delete(id: id)
        } catch {
            NexusLog.torrent.error("Torrent delete failed: \(error.localizedDescription, privacy: .private)")
        }
        await recordHistory(.removed, item, detail: deleteFiles ? "Files deleted" : nil)
        emit(.removed(id))
    }

    public func recheck(_ id: UUID) async throws {
        let s = try requireSession()
        let item = try requireItem(id)
        try s.recheck(item.infoHash)
    }

    /// Re-announces to trackers (and DHT unless the torrent is private).
    public func reannounce(_ id: UUID) async throws {
        let s = try requireSession()
        let item = try requireItem(id)
        try s.reannounce(item.infoHash)
    }

    public func setFilePriorities(_ id: UUID, priorities: [Int: TorrentFilePriority]) async throws {
        let s = try requireSession()
        let item = try requireItem(id)
        guard let current = s.files(item.infoHash) else {
            throw NexusError.torrent("File list is not available until metadata has been received")
        }
        var vector = current.map { UInt8(clamping: $0.priority) }
        for (index, priority) in priorities {
            guard index >= 0, index < vector.count else { throw NexusError.invalidArgument("file index \(index) out of range") }
            vector[index] = UInt8(priority.rawValue)
        }
        let status = s.status(item.infoHash)
        let wasAwaitingSelection = status.map { $0.hasMetadata && $0.totalWanted == 0 } ?? false
        try s.setFilePriorities(item.infoHash, vector)
        let nowWanted = zip(current, vector).contains { !$0.isPad && $1 > 0 }
        if wasAwaitingSelection, nowWanted {
            // While nothing was wanted libtorrent treated the torrent as finished, dropped its
            // seed connections as redundant and stopped considering known seeds as connect
            // candidates. Forget the stale entries, re-dial remembered peers and re-announce
            // so the new selection actually finds peers.
            try? s.clearPeers(item.infoHash)
            for peer in knownPeers[id] ?? [] { connect(peerAddress: peer, infoHash: item.infoHash, session: s) }
            try? s.reannounce(item.infoHash)
        }
        var files = current.map(\.entry)
        for (index, priority) in priorities where index < files.count { files[index].priority = priority }
        do {
            try await repository.replaceFiles(files, for: id)
        } catch {
            NexusLog.torrent.error("File priorities not persisted: \(error.localizedDescription, privacy: .private)")
        }
        resume.request(item.infoHash, session: s)
    }

    public func setSequential(_ id: UUID, enabled: Bool) async throws {
        let s = try requireSession()
        var item = try requireItem(id)
        try s.setSequential(item.infoHash, enabled)
        item.isSequential = enabled
        await persistAndPublish(item)
    }

    public func setLimits(_ id: UUID, download: Int64, upload: Int64, maxConnections: Int) async throws {
        let s = try requireSession()
        var item = try requireItem(id)
        guard maxConnections >= 0 else { throw NexusError.invalidArgument("negative connection limit") }
        try TorrentRateLimiter(session: s).apply(infoHash: item.infoHash, download: download, upload: upload)
        item.downloadLimit = download
        item.uploadLimit = upload
        item.maxConnections = maxConnections
        try s.setMaxConnections(item.infoHash, TorrentPriorityMapper.maxConnections(for: item, settings: settings))
        await persistAndPublish(item)
    }

    public func setSeedingPolicy(_ id: UUID, policy: SeedingPolicy) async throws {
        var item = try requireItem(id)
        item.seedingPolicy = policy
        seedLimitOverrides.remove(id)
        await persistAndPublish(item)
    }

    /// Download priority moves the torrent in the queue (high = top, low = bottom);
    /// upload priority sets its unchoke slots (low 2, normal = settings, high unlimited).
    public func setPriority(_ id: UUID, download: TorrentPriority, upload: TorrentPriority) async throws {
        let s = try requireSession()
        var item = try requireItem(id)
        if let move = TorrentPriorityMapper.queueMove(for: download) { try s.queueMove(item.infoHash, move) }
        try s.setMaxUploads(item.infoHash, TorrentPriorityMapper.maxUploads(for: upload, settings: settings))
        item.downloadPriority = download
        item.uploadPriority = upload
        if let st = s.status(item.infoHash) { item.queuePosition = st.queuePosition }
        await persistAndPublish(item)
    }

    /// Adds trackers in a new tier. Refused for private torrents (BEP 27).
    public func addTrackers(_ id: UUID, urls: [String]) async throws {
        let s = try requireSession()
        let item = try requireItem(id)
        let isPrivate = item.isPrivate || (s.status(item.infoHash)?.isPrivate ?? false)
        guard !isPrivate else { throw NexusError.unsupported("Trackers cannot be added to a private torrent") }
        let existing = s.trackers(item.infoHash) ?? []
        let newURLs = try TorrentAnnounceManager.validatedTrackers(urls, existing: existing.map(\.url))
        guard !newURLs.isEmpty else { return }
        let tier = (existing.map(\.tier).max() ?? -1) + 1
        for url in newURLs { try s.addTracker(item.infoHash, url: url, tier: tier) }
        let all = s.trackers(item.infoHash).map { announce.convert($0, infoHash: item.infoHash) } ?? []
        do {
            try await repository.replaceTrackers(all, for: id)
        } catch {
            NexusLog.torrent.error("Trackers not persisted: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Connects directly to a peer (`x.pe` peers, manual "Add peer", local swarms).
    public func connectPeer(_ id: UUID, host: String, port: Int) async throws {
        let s = try requireSession()
        let item = try requireItem(id)
        try s.connectPeer(item.infoHash, ip: host, port: port)
        knownPeers[id, default: []].insert(host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)")
    }

    /// Bencoded .torrent for a torrent whose metadata is known.
    public func exportTorrentFile(_ id: UUID) async throws -> Data {
        let s = try requireSession()
        let item = try requireItem(id)
        return try s.exportTorrent(item.infoHash)
    }

    public func pauseAll() async {
        for id in items.keys where items[id]?.isPaused == false {
            do { try await pauseTorrent(id, reason: nil) } catch {
                NexusLog.torrent.error("Pause failed: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    public func resumeAll() async {
        for id in items.keys where items[id]?.isPaused == true {
            do { try await resume(id) } catch {
                NexusLog.torrent.error("Resume failed: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    public func apply(settings newSettings: TorrentSettings) async {
        let previous = settings
        settings = newSettings
        proxy = await settingsService.current.downloads.proxy
        guard let s = session else { return }
        reconfigureSession(s)
        if previous.enablePEX != newSettings.enablePEX {
            NexusLog.torrent.info("PEX setting changes take effect after restarting the torrent engine")
        }
        if previous.maxUploadSlotsPerTorrent != newSettings.maxUploadSlotsPerTorrent
            || previous.maxConnectionsPerTorrent != newSettings.maxConnectionsPerTorrent {
            for item in items.values where idByHash[item.infoHash] != nil {
                try? s.setMaxUploads(item.infoHash, TorrentPriorityMapper.maxUploads(for: item.uploadPriority, settings: settings))
                try? s.setMaxConnections(item.infoHash, TorrentPriorityMapper.maxConnections(for: item, settings: settings))
            }
        }
    }

    public func setGlobalDownloadLimitOverride(_ bytesPerSecond: Int64?) async {
        globalDownloadOverride = bytesPerSecond
        if let s = session { reconfigureSession(s) }
    }

    func reconfigureSession(_ s: TorrentSession) {
        let config = SessionConfig.make(settings: settings, proxy: proxy, overrides: overrides,
                                        globalDownloadOverride: globalDownloadOverride, state: nil)
        do {
            try s.apply(config: config)
        } catch {
            NexusLog.torrent.error("Applying torrent settings failed: \(error.localizedDescription, privacy: .private)")
        }
    }
}
