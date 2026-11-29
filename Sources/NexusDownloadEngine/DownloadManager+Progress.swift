import Foundation
import NexusCore
import NexusNetworking
import NexusFileSystem

extension DownloadManager {
    static let progressInterval: TimeInterval = 0.25

    func startBackgroundTasks() {
        let ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.progressInterval * 1_000_000_000))
                guard let self else { return }
                await self.tick()
            }
        }
        let settingsStream = deps.settings.changes()
        let settingsTask = Task { [weak self] in
            for await next in settingsStream {
                guard let self else { return }
                await self.apply(settings: next)
            }
        }
        backgroundTasks = [ticker, settingsTask]
        if let reachability = deps.reachability {
            let updates = reachability.updates()
            backgroundTasks.append(Task { [weak self] in
                for await online in updates where online {
                    guard let self else { return }
                    await self.networkRestored()
                }
            })
        }
    }

    /// Publishes one batched progress event and periodically persists segment progress.
    func tick() async {
        guard !running.isEmpty else { return }
        let now = MonotonicClock.now()
        var snapshots: [DownloadProgressSnapshot] = []
        var updates: [DownloadProgressUpdate] = []
        let persistDue = now - lastPersist >= settings.resources.progressPersistInterval
        for (id, run) in running {
            guard let item = items[id] else { continue }
            var downloaded = item.downloadedBytes
            var total = item.totalBytes
            var connections = 0
            var segments: [SegmentProgress] = []
            if let coordinator = run.coordinator {
                let p = await coordinator.progress()
                downloaded = p.downloaded
                connections = p.activeConnections
                segments = p.segments
                if persistDue {
                    let committed = await coordinator.currentSegments()
                    updates.append(DownloadProgressUpdate(downloadID: id, downloadedBytes: p.downloaded, segments: committed))
                }
            } else if let box = run.progress {
                let v = box.value
                downloaded = v.done
                total = v.total ?? total
                connections = 1
            } else {
                continue
            }
            items[id]?.downloadedBytes = downloaded
            if items[id]?.totalBytes == nil, let total { items[id]?.totalBytes = total }
            let rate = speed.sample(id: id, downloaded: downloaded, at: now)
            snapshots.append(DownloadProgressSnapshot(
                id: id, status: items[id]?.status ?? item.status, downloadedBytes: downloaded, totalBytes: total,
                bytesPerSecond: rate, eta: SpeedMeter.eta(remaining: total.map { max(0, $0 - downloaded) }, rate: rate),
                activeConnections: connections, segments: segments))
        }
        if !snapshots.isEmpty { broadcaster.send(.progress(snapshots)) }
        if persistDue {
            lastPersist = now
            if !updates.isEmpty {
                do { try await deps.repository.saveProgress(updates) } catch {
                    NexusLog.download.error("progress persistence failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// Applies (changed) settings live: limits, connection budget, HTTP client.
    func apply(settings next: AppSettings) async {
        let previous = settings
        settings = next
        await globalLimiter.setLimit(globalOverride ?? next.downloads.globalSpeedLimit)
        if globalOverride == nil, previous.downloads.globalSpeedLimit != next.downloads.globalSpeedLimit {
            // Site videos are limited when yt-dlp starts: running ones restart with their new share.
            await reapplySiteLimits(onlyStricter: false)
        }
        await budget.setCapacity(next.resources.maxTotalHTTPConnections)
        let networkChanged = previous.downloads.proxy != next.downloads.proxy
            || previous.downloads.connectionTimeoutSeconds != next.downloads.connectionTimeoutSeconds
            || previous.downloads.userAgent != next.downloads.userAgent
            || previous.downloads.allowInsecureRedirects != next.downloads.allowInsecureRedirects
            || previous.resources.maxTotalHTTPConnections != next.resources.maxTotalHTTPConnections
            || previous.resources.writeBufferSize != next.resources.writeBufferSize
        if networkChanged || !started {
            // Running transfers keep their client; new connections use the new configuration.
            httpClient = deps.makeHTTPClient(next, deps.secretStore)
        }
        if started, next.downloads.maxConcurrentDownloads < previous.downloads.maxConcurrentDownloads {
            await enforceLimits()
        }
        schedule()
    }

    func networkRestored() {
        NexusLog.download.info("network available again")
        schedule()
    }
}

/// Restores downloads after a restart or crash.
///
/// - Active states (connecting/downloading/resuming/queued) become `.queued` when auto-resume is on,
///   otherwise `.paused`; `.pausing` becomes `.paused`; `.verifying` re-runs completion.
/// - Segment progress is trusted only up to what the partial file actually contains: missing
///   partial files reset progress to zero, short files clamp each segment.
struct DownloadRecoveryManager {
    let repository: any DownloadRepository
    let autoResume: Bool

    func recover() async throws -> [DownloadItem] {
        var result: [DownloadItem] = []
        for var item in try await repository.fetchAll() {
            var changed = false
            let target = DownloadStateMachine.recoveredState(for: item.status, autoResume: autoResume)
            if target != item.status {
                item.status = target
                changed = true
            }
            if item.status != .completed && item.status != .cancelled {
                let partial = TemporaryFileManager.partialURL(for: item.destinationURL)
                let segments = try await repository.fetchSegments(for: item.id)
                if !segments.isEmpty {
                    let size = (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? NSNumber)?.int64Value
                    var repaired = segments
                    if let size {
                        for i in repaired.indices {
                            let maxCommitted = max(0, size - repaired[i].start)
                            if repaired[i].downloaded > maxCommitted { repaired[i].downloaded = maxCommitted }
                        }
                    } else {
                        repaired = []
                    }
                    if repaired != segments {
                        try await repository.replaceSegments(repaired, for: item.id)
                    }
                    let bytes = SegmentPlanner.downloadedBytes(repaired)
                    if bytes != item.downloadedBytes {
                        item.downloadedBytes = bytes
                        changed = true
                    }
                } else if item.downloadedBytes != 0, item.kind == .http {
                    item.downloadedBytes = 0
                    changed = true
                }
            }
            if changed {
                item.updatedAt = Date()
                try await repository.update(item)
            }
            result.append(item)
        }
        return result
    }
}
