import Foundation
import NexusCore

/// Torrent actions.
extension AppModel {
    func resumeTorrents(_ ids: [UUID]) async {
        for id in ids { await perform("Resume torrent") { try await services.torrents.resume(id) } }
    }

    func pauseTorrents(_ ids: [UUID]) async {
        for id in ids { await perform("Pause torrent") { try await services.torrents.pause(id) } }
    }

    func stopTorrents(_ ids: [UUID]) async {
        for id in ids { await perform("Stop torrent") { try await services.torrents.stop(id) } }
    }

    /// Space-bar behaviour for torrents.
    func toggleTorrents(_ ids: [UUID]) async {
        for id in ids {
            guard let row = torrents.row(id) else { continue }
            if row.item.isPaused || row.state == .paused {
                await perform("Resume torrent") { try await services.torrents.resume(id) }
            } else {
                await perform("Pause torrent") { try await services.torrents.pause(id) }
            }
        }
    }

    func recheckTorrents(_ ids: [UUID]) async {
        for id in ids { await perform("Recheck") { try await services.torrents.recheck(id) } }
    }

    func reannounceTorrents(_ ids: [UUID]) async {
        for id in ids { await perform("Force reannounce") { try await services.torrents.reannounce(id) } }
    }

    func setSequential(_ ids: [UUID], enabled: Bool) async {
        for id in ids { await perform("Sequential download") { try await services.torrents.setSequential(id, enabled: enabled) } }
    }

    func setTorrentPriority(_ ids: [UUID], download: TorrentPriority, upload: TorrentPriority) async {
        for id in ids {
            await perform("Torrent priority") { try await services.torrents.setPriority(id, download: download, upload: upload) }
        }
    }

    func setTorrentLimits(_ id: UUID, download: Int64, upload: Int64, maxConnections: Int) async -> Bool {
        await perform("Torrent limits") {
            try await services.torrents.setLimits(id, download: max(0, download), upload: max(0, upload),
                                                  maxConnections: max(0, maxConnections))
        }
    }

    func setSeedingPolicy(_ id: UUID, policy: SeedingPolicy) async -> Bool {
        await perform("Seeding policy") { try await services.torrents.setSeedingPolicy(id, policy: policy) }
    }

    func addTrackers(_ id: UUID, urls: [String]) async -> Bool {
        let cleaned = urls.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return false }
        return await perform("Add trackers") { try await services.torrents.addTrackers(id, urls: cleaned) }
    }

    func setFilePriorities(_ id: UUID, priorities: [Int: TorrentFilePriority]) async -> Bool {
        guard !priorities.isEmpty else { return true }
        return await perform("File priorities") { try await services.torrents.setFilePriorities(id, priorities: priorities) }
    }

    func removeTorrents(_ ids: [UUID], deleteFiles: Bool) async {
        for id in ids {
            let ok = await perform(deleteFiles ? "Remove torrent and files" : "Remove torrent") {
                try await services.torrents.remove(id, deleteFiles: deleteFiles)
            }
            if ok {
                torrents.remove(id)
                coordinator.torrentSelection.remove(id)
            }
        }
    }

    /// Removes immediately when keeping files; asks for confirmation before deleting data
    /// (unless `settings.general.confirmBeforeDeletingFiles` is off).
    func requestRemoveTorrents(_ ids: [UUID], deleteFiles: Bool) {
        guard !ids.isEmpty else { return }
        guard deleteFiles, settings.general.confirmBeforeDeletingFiles else {
            Task { await removeTorrents(ids, deleteFiles: deleteFiles) }
            return
        }
        let name = ids.count == 1 ? (torrents.row(ids[0])?.item.name ?? "this torrent") : "\(ids.count) torrents"
        coordinator.pendingDeletion = DeletionRequest(
            target: .torrents(ids), deleteFiles: true,
            title: "Remove \(name) and delete its files?",
            message: "All downloaded data for the selected torrents will be deleted from disk. This can't be undone.")
    }

    func copyMagnets(_ ids: [UUID]) {
        let links = ids.compactMap { torrents.row($0).map { TorrentLinks.magnet(for: $0.item) } }
        guard !links.isEmpty else { return }
        SystemActions.copyToPasteboard(links.joined(separator: "\n"))
    }

    func revealTorrent(_ id: UUID) {
        guard let row = torrents.row(id) else { return }
        SystemActions.reveal(TorrentLinks.contentURL(for: row.item))
    }

    /// Performs a confirmed deletion request.
    func confirmDeletion(_ request: DeletionRequest) async {
        coordinator.pendingDeletion = nil
        switch request.target {
        case .downloads(let ids): await removeDownloads(ids, deleteFiles: request.deleteFiles)
        case .torrents(let ids): await removeTorrents(ids, deleteFiles: request.deleteFiles)
        }
    }
}
