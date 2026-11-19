import Foundation
import NexusCore

extension TorrentManager {
    /// Adds a magnet link or .torrent file.
    ///
    /// Validation happens before libtorrent sees the input: magnets via ``MagnetLinkParser``,
    /// .torrent bytes via ``TorrentParser`` (path traversal, piece sizes, limits), the save
    /// path via `PathSafety.validateDestinationDirectory`. Duplicates (same info-hash in
    /// memory, in the repository or in the session) throw ``NexusError/duplicate(_:)``.
    public func add(_ request: AddTorrentRequest) async throws -> TorrentItem {
        let s = try requireSession()
        let saveDirectory = try PathSafety.validateDestinationDirectory(await resolveSavePath(request.savePath))

        var item: TorrentItem
        var metadata: TorrentMetadataInfo?
        var magnet: MagnetLink?
        var options = TorrentSession.AddOptions()
        options.savePath = saveDirectory.path
        options.paused = request.startPaused
        options.autoManaged = !request.startPaused
        options.sequential = request.sequential
        options.downloadLimit = max(0, request.downloadLimit)
        options.uploadLimit = max(0, request.uploadLimit)
        options.maxConnections = settings.maxConnectionsPerTorrent
        options.maxUploads = TorrentPriorityMapper.maxUploads(for: .normal, settings: settings)

        switch request.source {
        case .magnet(let uri):
            let link = try MagnetLinkParser.parse(uri)
            magnet = link
            guard let canonical = link.canonicalInfoHash else { throw NexusError.invalidMagnet("missing info-hash") }
            try await ensureUnique(canonical)
            options.dontDownload = request.selectFilesAfterMetadata
            item = TorrentItem(infoHash: canonical, infoHashV1: link.infoHashV1, infoHashV2: link.infoHashV2,
                               name: link.displayName.map { FilenameSanitizer.sanitize($0) } ?? canonical,
                               magnetURI: link.uri, savePath: saveDirectory.path)
        case .torrentFile(let data):
            let meta = try TorrentParser.parse(data)
            metadata = meta
            guard let canonical = meta.canonicalInfoHash else { throw NexusError.invalidTorrent("no info-hash") }
            try await ensureUnique(canonical)
            options.filePriorities = try filePriorityVector(count: meta.files.count, overrides: request.filePriorities)
            item = TorrentItem(infoHash: canonical, infoHashV1: meta.infoHashV1, infoHashV2: meta.infoHashV2,
                               name: meta.name, savePath: saveDirectory.path, hasMetadata: true,
                               protocolVersion: meta.protocolVersion, isPrivate: meta.isPrivate,
                               totalWanted: meta.totalSize, totalSize: meta.totalSize,
                               pieceCount: meta.pieceCount, pieceLength: meta.pieceLength,
                               comment: meta.comment, createdBy: meta.createdBy, creationDate: meta.creationDate)
        }
        item.isPaused = request.startPaused
        item.state = request.startPaused ? .paused : .added
        item.isSequential = request.sequential
        item.downloadLimit = options.downloadLimit
        item.uploadLimit = options.uploadLimit
        item.seedingPolicy = request.seedingPolicy
        item.categoryID = request.categoryID

        let result: BridgeAddResult
        switch request.source {
        case .magnet(let uri): result = try s.addMagnet(uri, options: options)
        case .torrentFile(let data): result = try s.addTorrent(data, options: options)
        }
        // Register before any suspension so alerts for this torrent find it.
        item.infoHash = result.infoHash
        item.infoHashV1 = result.infoHashV1 ?? item.infoHashV1
        item.infoHashV2 = result.infoHashV2 ?? item.infoHashV2
        items[item.id] = item
        idByHash[result.infoHash] = item.id
        if let metadata { metadataCache[item.id] = metadata }

        do {
            try await repository.insert(item)
        } catch {
            items.removeValue(forKey: item.id)
            idByHash.removeValue(forKey: result.infoHash)
            metadataCache.removeValue(forKey: item.id)
            try? s.remove(result.infoHash, deleteFiles: false)
            if case NexusError.duplicate = NexusError.wrap(error) { throw NexusError.duplicate(item.infoHash) }
            throw NexusError.wrap(error)
        }

        await persistInitialBlobs(item, request: request, metadata: metadata, magnet: magnet, session: s)
        if let link = magnet {
            for peer in link.peers { connect(peerAddress: peer, infoHash: result.infoHash, session: s) }
            if !link.peers.isEmpty { knownPeers[item.id] = Set(link.peers) }
        }
        resume.request(result.infoHash, session: s)
        emit(.added(items[item.id] ?? item))
        await recordHistory(.added, item)
        NexusLog.torrent.info("Added torrent \(item.infoHash, privacy: .public)")
        return items[item.id] ?? item
    }

    /// Effective save directory: request, then torrent default, then general default, then ~/Downloads.
    func resolveSavePath(_ requested: String?) async -> String {
        if let p = requested, !p.isEmpty { return p }
        if !settings.defaultSavePath.isEmpty { return settings.defaultSavePath }
        return await settingsService.defaultDownloadDirectory()
    }

    func ensureUnique(_ infoHash: String) async throws {
        if idByHash[infoHash] != nil { throw NexusError.duplicate(infoHash) }
        if (try? await repository.fetch(infoHash: infoHash)) != nil { throw NexusError.duplicate(infoHash) }
    }

    func filePriorityVector(count: Int, overrides: [Int: TorrentFilePriority]) throws -> [UInt8] {
        guard !overrides.isEmpty else { return [] }
        var vector = [UInt8](repeating: UInt8(TorrentFilePriority.normal.rawValue), count: count)
        for (index, priority) in overrides {
            guard index >= 0, index < count else { throw NexusError.invalidArgument("file index \(index) out of range") }
            vector[index] = UInt8(priority.rawValue)
        }
        return vector
    }

    /// Files, trackers, .torrent blob and blob reference for a newly added torrent.
    private func persistInitialBlobs(_ item: TorrentItem, request: AddTorrentRequest, metadata: TorrentMetadataInfo?,
                                     magnet: MagnetLink?, session s: TorrentSession) async {
        var metadataPath: String?
        if case .torrentFile(let data) = request.source, let url = try? storage.metadataURL(for: item.infoHash) {
            do {
                try storage.write(data, to: url)
                metadataPath = url.path
            } catch {
                NexusLog.torrent.error("Cannot store .torrent: \(error.localizedDescription, privacy: .private)")
            }
        }
        do {
            if let files = s.files(item.infoHash)?.map(\.entry) {
                try await repository.replaceFiles(files, for: item.id)
            } else if let metadata {
                try await repository.replaceFiles(metadata.files, for: item.id)
            }
            let trackerTiers = metadata?.trackers ?? magnet.map { [$0.trackers] } ?? []
            let trackers = trackerTiers.enumerated().flatMap { tier, urls in
                urls.map { TorrentTrackerInfo(url: $0, tier: tier) }
            }
            try await repository.replaceTrackers(trackers, for: item.id)
            try await repository.saveBlobReference(TorrentBlobReference(
                torrentID: item.id, metadataPath: metadataPath,
                resumeDataPath: (try? storage.resumeURL(for: item.infoHash))?.path, resumeDataSize: 0))
        } catch {
            NexusLog.torrent.error("Cannot persist torrent details: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Connects to a "host:port" / "[v6]:port" peer address (from `x.pe` or the UI).
    func connect(peerAddress: String, infoHash: String, session s: TorrentSession) {
        guard let normalized = MagnetLinkParser.normalizePeer(peerAddress),
              let colon = normalized.lastIndex(of: ":"), let port = Int(normalized[normalized.index(after: colon)...])
        else { return }
        var host = String(normalized[..<colon])
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        do {
            try s.connectPeer(infoHash, ip: host, port: port)
        } catch {
            NexusLog.torrent.debug("connect_peer failed: \(error.localizedDescription, privacy: .private)")
        }
    }
}
