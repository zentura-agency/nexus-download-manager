import Foundation
import NexusCore

extension TorrentManager {
    /// Handles one alert forwarded by the session's alert pump.
    func handle(_ alert: BridgeAlert) async {
        let hash = alert.infoHash
        let id = hash.flatMap { idByHash[$0] }
        switch alert.kind {
        case .saveResumeData:
            if let hash, let id, let data = alert.data, !data.isEmpty {
                await storeResumeData(data, id: id, infoHash: hash)
                resume.completed(hash, success: true)
            } else if let hash {
                resume.completed(hash, success: false)
            }
        case .saveResumeDataFailed:
            if let hash { resume.completed(hash, success: false) }
        case .metadataReceived:
            if let id, let hash { await handleMetadataReceived(id: id, infoHash: hash) }
        case .torrentFinished, .stateChanged, .torrentPaused, .torrentResumed, .torrentChecked:
            if let hash, id != nil { await refresh(infoHash: hash) }
        case .torrentError, .fileError:
            NexusLog.torrent.error("Torrent error: \(alert.message, privacy: .private)")
            if let id, var item = items[id] {
                item.errorMessage = alert.message
                item.state = .error
                await persistAndPublish(item)
                emit(.error(id, alert.message))
                await recordHistory(.failed, item, detail: alert.message)
            }
        case .trackerAnnounce:
            if let hash, let url = alert.stringValue { announce.recordAnnounce(infoHash: hash, url: url) }
        case .trackerReply:
            if let hash, let url = alert.stringValue { announce.recordReply(infoHash: hash, url: url) }
        case .trackerError, .trackerWarning:
            if let hash, let url = alert.stringValue {
                announce.recordMessage(infoHash: hash, url: url, message: alert.message)
            }
            if let host = alert.stringValue.flatMap(URL.init(string:))?.host {
                // Host only: private-tracker passkeys are often part of the announce path.
                NexusLog.torrent.debug("Tracker \(host, privacy: .public): \(alert.message, privacy: .private)")
            }
        case .listenSucceeded:
            cachedSessionStats.isListening = true
            if alert.intValue > 0 { cachedSessionStats.listenPort = alert.intValue }
            NexusLog.torrent.info("Listening on port \(alert.intValue, privacy: .public)")
        case .listenFailed:
            NexusLog.torrent.error("Listen failed: \(alert.message, privacy: .private)")
            emit(.error(nil, "Could not open listen port: \(alert.message)"))
        case .torrentRemoved, .torrentDeleted:
            NexusLog.torrent.debug("\(alert.message, privacy: .private)")
        case .torrentDeleteFailed:
            NexusLog.torrent.error("Deleting torrent files failed: \(alert.message, privacy: .private)")
            emit(.error(nil, "Deleting files failed: \(alert.message)"))
        case .addTorrentFailed:
            NexusLog.torrent.error("Adding torrent failed: \(alert.message, privacy: .private)")
        case .hashFailed:
            NexusLog.torrent.debug("Hash check failed for piece \(alert.intValue, privacy: .public)")
        case .performanceWarning:
            NexusLog.torrent.info("libtorrent performance warning: \(alert.message, privacy: .private)")
        case .dhtBootstrap:
            NexusLog.torrent.info("DHT bootstrapped")
        case .sessionStats:
            cachedSessionStats.dhtNodes = alert.intValue
            cachedSessionStats.connectedPeers = alert.intValue2
        }
    }

    /// Writes `<hash>.resume` (atomic, 0600) and updates the blob reference.
    func storeResumeData(_ data: Data, id: UUID, infoHash: String) async {
        do {
            let url = try storage.resumeURL(for: infoHash)
            try storage.write(data, to: url)
            let existing = try? await repository.fetchBlobReference(for: id)
            let metadataURL = try storage.metadataURL(for: infoHash)
            let metadataPath = existing?.metadataPath
                ?? (FileManager.default.fileExists(atPath: metadataURL.path) ? metadataURL.path : nil)
            try await repository.saveBlobReference(TorrentBlobReference(
                torrentID: id, metadataPath: metadataPath, resumeDataPath: url.path,
                resumeDataSize: Int64(data.count)))
        } catch {
            NexusLog.torrent.error("Saving resume data failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Magnet metadata arrived: validate it with ``TorrentParser`` (unsafe paths are rejected
    /// and the torrent is dropped from the session), store the .torrent, update name, files
    /// and trackers, publish `.metadataReceived`.
    func handleMetadataReceived(id: UUID, infoHash: String) async {
        guard let s = session, var item = items[id] else { return }
        let parsed: TorrentMetadataInfo
        let torrentData: Data
        do {
            torrentData = try s.exportTorrent(infoHash)
            parsed = try TorrentParser.parse(torrentData)
        } catch {
            NexusLog.torrent.error("Rejected metadata for \(infoHash, privacy: .public): \(error.localizedDescription, privacy: .private)")
            try? s.remove(infoHash, deleteFiles: false)
            idByHash.removeValue(forKey: infoHash)
            item.state = .error
            item.isPaused = true
            item.errorMessage = "Rejected torrent metadata: \(error.localizedDescription)"
            await persistAndPublish(item)
            emit(.error(id, item.errorMessage ?? "Rejected torrent metadata"))
            await recordHistory(.failed, item, detail: item.errorMessage)
            return
        }
        var metadataPath: String?
        do {
            let url = try storage.metadataURL(for: infoHash)
            try storage.write(torrentData, to: url)
            metadataPath = url.path
        } catch {
            NexusLog.torrent.error("Cannot store metadata: \(error.localizedDescription, privacy: .private)")
        }
        let liveFiles = s.files(infoHash)?.map(\.entry) ?? parsed.files
        var meta = parsed
        meta.files = liveFiles
        meta.trackers = s.metadata(infoHash)?.trackers ?? parsed.trackers
        metadataCache[id] = meta

        item.name = parsed.name
        item.hasMetadata = true
        item.infoHashV1 = item.infoHashV1 ?? parsed.infoHashV1
        item.infoHashV2 = item.infoHashV2 ?? parsed.infoHashV2
        item.protocolVersion = parsed.protocolVersion
        item.isPrivate = parsed.isPrivate
        item.totalSize = parsed.totalSize
        item.pieceCount = parsed.pieceCount
        item.pieceLength = parsed.pieceLength
        item.comment = parsed.comment
        item.createdBy = parsed.createdBy
        item.creationDate = parsed.creationDate
        items[id] = item
        do {
            try await repository.replaceFiles(liveFiles, for: id)
            let trackers = s.trackers(infoHash).map { announce.convert($0, infoHash: infoHash) } ?? []
            try await repository.replaceTrackers(trackers, for: id)
            if let metadataPath {
                let existing = try? await repository.fetchBlobReference(for: id)
                try await repository.saveBlobReference(TorrentBlobReference(
                    torrentID: id, metadataPath: metadataPath, resumeDataPath: existing?.resumeDataPath,
                    resumeDataSize: existing?.resumeDataSize ?? 0))
            }
        } catch {
            NexusLog.torrent.error("Persisting metadata failed: \(error.localizedDescription, privacy: .private)")
        }
        await persistAndPublish(items[id] ?? item)
        emit(.metadataReceived(id, meta))
        resume.request(infoHash, session: s)
        await refresh(infoHash: infoHash)
    }
}
