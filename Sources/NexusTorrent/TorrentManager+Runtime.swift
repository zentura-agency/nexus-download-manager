import Foundation
import NexusCore

extension TorrentManager {
    /// One stats tick (~1 Hz): refreshes every torrent, publishes `.stats` / `.sessionStats`,
    /// enforces seeding limits and runs the periodic persistence jobs.
    func tick() async {
        guard let s = session else { return }
        let statuses = s.allStatuses()
        s.postStats()
        var batch: [TorrentRuntimeStats] = []
        batch.reserveCapacity(statuses.count)
        var down: Int64 = 0
        var up: Int64 = 0
        for st in statuses {
            if let stats = await ingest(st) { batch.append(stats) }
            down += st.downloadRate
            up += st.uploadRate
        }
        if !batch.isEmpty { emit(.stats(batch)) }
        let listen = s.listenInfo()
        cachedSessionStats.downloadRate = down
        cachedSessionStats.uploadRate = up
        cachedSessionStats.isListening = listen.isListening
        cachedSessionStats.listenPort = listen.port > 0 ? listen.port : nil
        emit(.sessionStats(cachedSessionStats))

        let now = Date()
        if now.timeIntervalSince(lastStatsPersist) >= overrides.statsPersistInterval {
            await persistStats(all: false)
        }
        if now.timeIntervalSince(lastResumeSweep) >= overrides.resumeSaveInterval {
            lastResumeSweep = now
            for st in statuses where st.needSaveResume && st.hasMetadata { resume.request(st.infoHash, session: s) }
        }
        for st in statuses where st.hasMetadata && TorrentStateMapper.state(for: st) == .downloading {
            guard let id = idByHash[st.infoHash],
                  pieceManager.shouldPersist(id, now: now, interval: overrides.pieceMapPersistInterval) else { continue }
            await persistPieceMapAndPeers(id, infoHash: st.infoHash, session: s)
        }
    }

    /// Folds a libtorrent status into the torrent's item: state changes publish `.updated`,
    /// completion publishes `.finished` (+ history), seeding limits pause the torrent.
    /// Returns the runtime stats row for the torrent (nil when unknown).
    @discardableResult
    func ingest(_ st: BridgeStatus) async -> TorrentRuntimeStats? {
        guard let id = idByHash[st.infoHash], var item = items[id] else { return nil }
        let before = item
        item.state = TorrentStateMapper.state(for: st)
        item.isPaused = st.isPaused && !st.isAutoManaged
        item.hasMetadata = st.hasMetadata
        if st.hasMetadata, !st.name.isEmpty { item.name = st.name }
        item.isPrivate = item.isPrivate || st.isPrivate
        item.isSequential = st.isSequential
        item.totalWanted = st.totalWanted
        item.totalWantedDone = st.totalWantedDone
        if st.totalSize > 0 { item.totalSize = st.totalSize }
        if st.numPieces > 0 { item.pieceCount = st.numPieces }
        if st.pieceLength > 0 { item.pieceLength = st.pieceLength }
        item.progress = st.progress
        item.downloadedBytes = st.allTimeDownload
        item.uploadedBytes = st.allTimeUpload
        item.queuePosition = st.queuePosition
        item.activeSeconds = st.activeDuration
        item.seedingSeconds = max(st.seedingDuration, st.finishedDuration)
        item.errorMessage = st.hasError ? st.error : nil

        let complete = TorrentStateMapper.isComplete(st)
        var justCompleted = false
        if complete, item.completedAt == nil {
            item.completedAt = Date()
            justCompleted = true
        } else if !complete, item.completedAt != nil, st.hasMetadata, st.totalWantedDone < st.totalWanted,
                  item.state == .downloading {
            item.completedAt = nil  // more files were selected: completes again later
        }

        let changed = before.state != item.state || before.isPaused != item.isPaused
            || before.hasMetadata != item.hasMetadata || before.name != item.name
            || before.errorMessage != item.errorMessage || before.completedAt != item.completedAt
            || before.isSequential != item.isSequential || before.queuePosition != item.queuePosition
        items[id] = item
        dirtyStats.insert(id)
        if changed { await persistAndPublish(item) }

        if justCompleted {
            NexusLog.torrent.info("Torrent completed \(item.infoHash, privacy: .public)")
            emit(.finished(id))
            await recordHistory(.completed, item, bytes: st.totalWanted)
            if let s = session {
                resume.request(st.infoHash, session: s)
                await persistPieceMapAndPeers(id, infoHash: st.infoHash, session: s)
            }
        }

        if complete, !item.isPaused, !seedLimitOverrides.contains(id),
           case .stop(let reason) = seedingDecision(item, st) {
            NexusLog.torrent.info("Seeding limit reached for \(item.infoHash, privacy: .public)")
            do { try await pauseTorrent(id, reason: reason) } catch {
                NexusLog.torrent.error("Seeding stop failed: \(error.localizedDescription, privacy: .private)")
            }
        }

        let current = items[id] ?? item
        let remaining = max(0, st.totalWanted - st.totalWantedDone)
        let eta: TimeInterval? = (!complete && st.downloadRate > 0) ? Double(remaining) / Double(st.downloadRate) : nil
        return TorrentRuntimeStats(
            id: id, state: current.state, progress: st.progress, downloadRate: st.downloadRate,
            uploadRate: st.uploadRate, connectedPeers: st.numPeers, connectedSeeds: st.numSeeds,
            totalSeeds: st.numComplete, totalPeers: st.numIncomplete, totalWanted: st.totalWanted,
            totalWantedDone: st.totalWantedDone, allTimeDownload: st.allTimeDownload,
            allTimeUpload: st.allTimeUpload, sessionDownload: st.totalPayloadDownload,
            sessionUpload: st.totalPayloadUpload, eta: eta,
            distributedCopies: st.distributedCopies, activeSeconds: st.activeDuration,
            seedingSeconds: current.seedingSeconds, errorMessage: current.errorMessage)
    }

    /// Effective seeding decision for a completed torrent.
    func seedingDecision(_ item: TorrentItem, _ st: BridgeStatus) -> SeedingPolicyEvaluator.Decision {
        let ratio = SeedingPolicyEvaluator.ratio(upload: st.allTimeUpload, download: st.allTimeDownload,
                                                 totalDone: st.totalDone)
        return SeedingPolicyEvaluator.evaluate(policy: item.seedingPolicy, global: settings, ratio: ratio,
                                               seedingSeconds: max(st.seedingDuration, st.finishedDuration))
    }

    /// Re-reads one torrent's status (after an alert) and folds it in.
    func refresh(infoHash: String) async {
        guard let s = session, let st = s.status(infoHash) else { return }
        await ingest(st)
    }

    /// Batched stats write (`TorrentRepository.saveStats`).
    func persistStats(all: Bool) async {
        let ids = all ? Set(items.keys) : dirtyStats
        dirtyStats.removeAll()
        lastStatsPersist = Date()
        let rows = ids.compactMap { items[$0] }
        guard !rows.isEmpty else { return }
        do {
            try await repository.saveStats(rows)
        } catch {
            NexusLog.torrent.error("Saving torrent stats failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    func persistPieceMapAndPeers(_ id: UUID, infoHash: String, session s: TorrentSession) async {
        do {
            if let map = s.pieces(infoHash) { try await repository.savePieceMap(map, for: id) }
            let peers = PeerManager.convert(s.peers(infoHash), maskAddresses: false)
            if !peers.isEmpty { try await repository.replacePeers(PeerManager.storedPeers(peers), for: id) }
        } catch {
            NexusLog.torrent.error("Saving piece map failed: \(error.localizedDescription, privacy: .private)")
        }
    }
}
