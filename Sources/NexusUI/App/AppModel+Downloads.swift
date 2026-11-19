import Foundation
import NexusCore

/// Download actions. Every method reports failures through the coordinator's banners.
extension AppModel {
    func pauseDownloads(_ ids: [UUID]) async {
        for id in ids where downloads.row(id)?.status.canPause ?? true {
            await perform("Pause") { try await services.downloads.pause(id) }
        }
    }

    func resumeDownloads(_ ids: [UUID]) async {
        for id in ids where downloads.row(id)?.status.canResume ?? true {
            await perform("Resume") { try await services.downloads.resume(id) }
        }
    }

    /// Space-bar behaviour: pauses running downloads and resumes paused/failed ones.
    func toggleDownloads(_ ids: [UUID]) async {
        for id in ids {
            guard let status = downloads.row(id)?.status else { continue }
            if status.canPause {
                await perform("Pause") { try await services.downloads.pause(id) }
            } else if status.canResume {
                await perform("Resume") { try await services.downloads.resume(id) }
            }
        }
    }

    func retryDownloads(_ ids: [UUID]) async {
        for id in ids where downloads.row(id)?.status.canRetry ?? true {
            await perform("Retry") { try await services.downloads.retry(id) }
        }
    }

    func cancelDownloads(_ ids: [UUID]) async {
        for id in ids where !(downloads.row(id)?.status.isFinished ?? false) {
            await perform("Cancel") { try await services.downloads.cancel(id) }
        }
    }

    /// Removes records (and optionally files) immediately. Use ``requestRemoveDownloads(_:deleteFiles:)``
    /// from UI so deleting files is confirmed first.
    func removeDownloads(_ ids: [UUID], deleteFiles: Bool) async {
        for id in ids {
            let ok = await perform(deleteFiles ? "Remove and delete file" : "Remove") {
                try await services.downloads.remove(id, deleteFile: deleteFiles)
            }
            if ok {
                downloads.remove(id)
                coordinator.downloadSelection.remove(id)
            }
        }
    }

    /// Removes immediately when keeping files; asks for confirmation before deleting files
    /// (unless `settings.general.confirmBeforeDeletingFiles` is off).
    func requestRemoveDownloads(_ ids: [UUID], deleteFiles: Bool) {
        guard !ids.isEmpty else { return }
        if !deleteFiles && ids.count > 1 {
            // B28: removing several entries at once is confirmed (files are kept).
            coordinator.pendingDeletion = DeletionRequest(
                target: .downloads(ids), deleteFiles: false,
                title: "Remove \(ids.count) downloads from the list?",
                message: "The downloaded files stay on your Mac. Only the entries in Nexus are removed.")
            return
        }
        guard deleteFiles, settings.general.confirmBeforeDeletingFiles else {
            Task { await removeDownloads(ids, deleteFiles: deleteFiles) }
            return
        }
        let name = ids.count == 1 ? (downloads.row(ids[0])?.item.fileName ?? "this download") : "\(ids.count) downloads"
        coordinator.pendingDeletion = DeletionRequest(
            target: .downloads(ids), deleteFiles: true,
            title: "Remove \(name) and delete the file\(ids.count == 1 ? "" : "s")?",
            message: "The downloaded or partial file will be deleted from disk. This can't be undone.")
    }

    /// Computes SHA-256 and reports whether it matches the expected hash.
    func verifyDownload(_ id: UUID) async {
        do {
            let hash = try await services.downloads.verify(id)
            let expected = downloads.row(id)?.item.expectedSHA256?.lowercased()
            if let expected, !expected.isEmpty {
                if expected == hash.lowercased() {
                    coordinator.inform("Checksum verified", "SHA-256 matches the expected value.", style: .success)
                } else {
                    coordinator.report(NexusError.checksumMismatch(expected: expected, actual: hash), context: "Verify SHA-256")
                }
            } else {
                coordinator.inform("SHA-256", hash, style: .success)
            }
        } catch {
            coordinator.report(error, context: "Verify SHA-256")
        }
    }

    /// Asks for a folder, then moves the downloads there.
    func chooseFolderAndMove(_ ids: [UUID]) async {
        let start = ids.first.flatMap { downloads.row($0)?.item.destinationDirectory }
        guard let folder = await SystemActions.chooseDirectory(title: "Move Downloads", startingAt: start) else { return }
        await moveDownloads(ids, toDirectory: folder.path)
    }

    func moveDownloads(_ ids: [UUID], toDirectory directory: String) async {
        for id in ids {
            await perform("Move") { try await services.downloads.move(id, toDirectory: directory) }
        }
    }

    func renameDownload(_ id: UUID, to name: String) async -> Bool {
        let sanitized = FilenameSanitizer.sanitize(name)
        return await perform("Rename") { try await services.downloads.rename(id, to: sanitized) }
    }

    func setDownloadPriority(_ ids: [UUID], _ priority: DownloadPriority) async {
        for id in ids {
            await perform("Change priority") { try await services.downloads.setPriority(id, priority: priority) }
        }
    }

    func setDownloadQueue(_ ids: [UUID], queueID: Int64) async {
        for id in ids {
            await perform("Change queue") { try await services.downloads.setQueue(id, queueID: queueID) }
        }
    }

    func setDownloadSpeedLimit(_ ids: [UUID], bytesPerSecond: Int64?) async -> Bool {
        var ok = true
        for id in ids {
            let limit = bytesPerSecond.flatMap { $0 > 0 ? $0 : nil }
            ok = await perform("Set speed limit") { try await services.downloads.setSpeedLimit(id, bytesPerSecond: limit) } && ok
        }
        return ok
    }

    func reorderQueue(_ queueID: Int64, orderedIDs: [UUID]) async {
        await perform("Reorder queue") { try await services.downloads.reorder(queueID: queueID, orderedIDs: orderedIDs) }
    }

    /// Opens a completed download with its default application.
    func openDownload(_ id: UUID) {
        guard let row = downloads.row(id), row.status == .completed else { return }
        if !SystemActions.open(row.item.destinationURL) {
            coordinator.report(NexusError.notFound(row.item.destinationURL.path), context: "Open")
        }
    }

    func revealDownload(_ id: UUID) {
        guard let row = downloads.row(id) else { return }
        SystemActions.reveal(row.item.destinationURL)
    }

    func copyDownloadURLs(_ ids: [UUID]) {
        let urls = ids.compactMap { downloads.row($0)?.item.url.absoluteString }
        guard !urls.isEmpty else { return }
        SystemActions.copyToPasteboard(urls.joined(separator: "\n"))
    }

    // MARK: Global

    /// Pauses every HTTP download and torrent.
    func pauseAll() async {
        await services.downloads.pauseAll()
        await services.torrents.pauseAll()
    }

    /// Resumes every HTTP download and torrent.
    func resumeAll() async {
        await services.downloads.resumeAll()
        await services.torrents.resumeAll()
    }

    func retryFailed() async {
        await services.downloads.retryFailed()
    }
}
