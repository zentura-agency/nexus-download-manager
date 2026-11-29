import Foundation
import NexusCore
import NexusNetworking
import NexusFileSystem

extension DownloadManager {
    /// Runs one download from `.queued` to completion, failure or a requested stop.
    func execute(_ id: UUID) async {
        defer { finishExecution(id) }
        do {
            try await transition(id, to: .connecting) { $0.errorMessage = nil }
            guard let kind = items[id]?.kind else { return }
            switch kind {
            case .http: try await runHTTP(id)
            case .ftp: try await runFTP(id)
            case .hls, .dash, .site: try await runMedia(id)
            }
            try Task.checkCancellation()
            try await complete(id)
        } catch {
            await handleExecutionError(id, error)
        }
    }

    private func finishExecution(_ id: UUID) {
        let intended = stopIntents[id] != nil
        running[id] = nil
        siteRateLimits[id] = nil
        speed.reset(id)
        if !intended { schedule() }
        updateSleepGuard()
    }

    private func handleExecutionError(_ id: UUID, _ error: any Error) async {
        // A requested stop (pause/cancel/remove/shutdown) is completed by its initiator.
        if stopIntents[id] != nil { return }
        let wrapped = NexusError.wrap(error)
        if case .cancelled = wrapped, Task.isCancelled { return }
        // N2: a network error while the Mac is offline is not a failure: wait in the queue and
        // continue (keeping progress) when the network returns (networkRestored → schedule).
        if wrapped.isRetryable, deps.reachability?.isSatisfied == false,
           let status = items[id]?.status, DownloadStateMachine.canTransition(from: status, to: .queued) {
            NexusLog.download.info("offline: download waits for the network")
            _ = try? await transition(id, to: .queued) { $0.errorMessage = "Waiting for the network…" }
            return
        }
        NexusLog.download.error("download failed: \(wrapped.localizedDescription, privacy: .public)")
        guard let status = items[id]?.status, DownloadStateMachine.canTransition(from: status, to: .failed) else { return }
        do {
            try await transition(id, to: .failed) { item in
                item.errorMessage = wrapped.localizedDescription
                if case .httpStatus(let code) = wrapped { item.httpStatus = code }
            }
        } catch {
            NexusLog.download.error("cannot record failure: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: HTTP

    private func runHTTP(_ id: UUID) async throws {
        var restartedAfterChange = false
        var rangesDisabled = false
        while true {
            try Task.checkCancellation()
            if items[id]?.supportsRanges == nil || items[id]?.finalURL == nil {
                try await refreshResourceInfoRetrying(id)
            }
            do {
                try await runHTTPPass(id)
                return
            } catch TransferSignal.rangeIgnored where !rangesDisabled {
                rangesDisabled = true
                NexusLog.download.info("server ignored Range; falling back to a single connection")
                items[id]?.supportsRanges = false
                await resetTransfer(id, keepValidators: true)
            } catch NexusError.resourceChanged(let reason) where !restartedAfterChange {
                restartedAfterChange = true
                NexusLog.download.info("resource changed (\(reason, privacy: .public)); restarting from scratch")
                await resetTransfer(id, keepValidators: false)
                try await refreshResourceInfo(id)
            }
        }
    }

    /// ``refreshResourceInfo(_:)`` with the download's retry policy: temporary failures at the start
    /// (429, 503, 500, timeouts, dropped connections) are retried with backoff, honoring
    /// `Retry-After`, instead of failing the download at once (B23). Retry-After is honored for transfers; the start probe uses backoff.
    private func refreshResourceInfoRetrying(_ id: UUID) async throws {
        let policy = RetryPolicy(maxAttempts: settings.downloads.maxRetries, baseDelay: settings.downloads.retryBaseDelaySeconds)
        var attempt = 0
        while true {
            do {
                try await refreshResourceInfo(id)
                return
            } catch {
                let wrapped = NexusError.wrap(error)
                if case .cancelled = wrapped { throw CancellationError() }
                // N3: don't spend start retries while offline.
                if wrapped.isRetryable, deps.reachability?.isSatisfied == false {
                    while deps.reachability?.isSatisfied == false { try await Task.sleep(nanoseconds: 1_000_000_000) }
                    continue
                }
                attempt += 1
                guard policy.shouldRetry(attempt: attempt, error: wrapped) else { throw wrapped }
                let hint: TimeInterval? = nil // the probe error carries no Retry-After; plain backoff
                NexusLog.download.info("start probe retry \(attempt): \(wrapped.localizedDescription, privacy: .public)")
                try await Task.sleep(nanoseconds: UInt64(policy.delay(forAttempt: attempt, retryAfter: hint) * 1_000_000_000))
                try Task.checkCancellation()
            }
        }
    }

    /// Probes the resource and records size, validators and range support.
    private func refreshResourceInfo(_ id: UUID) async throws {
        guard let item = items[id] else { return }
        let creds = try AuthenticationManager(store: deps.secretStore).credentials(for: id)
        let cookies = item.hasCookies ? try CookieManager(store: deps.secretStore).cookies(for: id) : nil
        let headers = (try? await deps.repository.fetchHeaders(for: id)) ?? []
        let info = try await httpClient.probe(url: item.url, headers: headers, cookies: cookies, credentials: creds,
                                              userAgent: item.userAgent ?? settings.downloads.userAgent,
                                              referrer: item.referrer)
        guard var current = items[id] else { return }
        current.finalURL = info.finalURL
        current.supportsRanges = info.acceptsRanges
        current.totalBytes = info.contentLength
        current.etag = info.etag
        current.lastModified = info.lastModified
        current.mimeType = current.mimeType ?? info.mimeType
        current.httpStatus = info.statusCode
        items[id] = current
        try await stateManager.save(&current)
    }

    /// Discards partial data and segments so the next pass starts at byte 0.
    private func resetTransfer(_ id: UUID, keepValidators: Bool) async {
        guard let item = items[id] else { return }
        let partial = TemporaryFileManager.partialURL(for: item.destinationURL)
        try? FileManager.default.removeItem(at: partial)
        try? await deps.repository.replaceSegments([], for: id)
        items[id]?.downloadedBytes = 0
        if !keepValidators {
            items[id]?.etag = nil
            items[id]?.lastModified = nil
            items[id]?.totalBytes = nil
            items[id]?.supportsRanges = nil
        }
    }

    private func runHTTPPass(_ id: UUID) async throws {
        guard let item = items[id] else { return }
        let minimumSegment = settings.downloads.minimumSegmentSize
        let total = item.totalBytes
        let ranged = item.supportsRanges == true && (total ?? 0) >= 2 * minimumSegment
        let partial = TemporaryFileManager.partialURL(for: item.destinationURL)

        var segments = try await deps.repository.fetchSegments(for: id)
        let partialExists = FileManager.default.fileExists(atPath: partial.path)
        if !segments.isEmpty {
            let coverageOK = total.map { SegmentPlanner.validateCoverage(segments, totalSize: $0) } ?? (segments.count == 1)
            if !partialExists || !coverageOK || (!ranged && segments.count > 1) {
                segments = []
            } else if !ranged {
                // Without ranges we cannot continue mid-file.
                segments = segments.map { var s = $0; s.downloaded = 0; return s }
            }
        }
        if let total { try deps.locations.ensureFreeSpace(max(0, total - SegmentPlanner.downloadedBytes(segments)),
                                                          at: URL(fileURLWithPath: item.destinationDirectory)) }
        let writer = try SparseFileWriter(url: partial, preallocateSize: ranged ? total : nil,
                                          truncate: segments.isEmpty)
        let auth = AuthenticationManager(store: deps.secretStore)
        let context = TransferContext(
            downloadID: id, url: item.finalURL ?? item.url,
            headers: (try? await deps.repository.fetchHeaders(for: id)) ?? [],
            cookies: item.hasCookies ? try CookieManager(store: deps.secretStore).cookies(for: id) : nil,
            credentials: try auth.credentials(for: id),
            userAgent: item.userAgent ?? settings.downloads.userAgent, referrer: item.referrer,
            identity: ResourceIdentity(etag: item.etag, lastModified: item.lastModified, totalBytes: total),
            ranged: ranged, totalBytes: total, maxConnections: item.maxConnections,
            adaptive: settings.downloads.adaptiveConnections, minimumSegmentSize: minimumSegment,
            retryPolicy: RetryPolicy(maxAttempts: settings.downloads.maxRetries,
                                     baseDelay: settings.downloads.retryBaseDelaySeconds),
            timeout: settings.downloads.connectionTimeoutSeconds)
        let reachability = deps.reachability
        let coordinator = DownloadCoordinator(
            context: context, client: httpClient, writer: writer, segments: segments, budget: budget,
            limiter: RateLimiterChain([limiter(for: id), globalLimiter]),
            isOnline: { reachability?.isSatisfied ?? true })
        running[id]?.coordinator = coordinator
        if items[id]?.status == .connecting {
            try await transition(id, to: .downloading) { $0.startedAt = $0.startedAt ?? Date() }
        }
        do {
            let final = try await coordinator.run()
            try await writer.synchronize(full: true)
            if let total, total > 0 { try await writer.truncate(to: total) }
            try await writer.close()
            await persistSegments(id, final)
            if total == nil { items[id]?.totalBytes = SegmentPlanner.downloadedBytes(final) }
            items[id]?.downloadedBytes = SegmentPlanner.downloadedBytes(final)
        } catch {
            let current = await coordinator.currentSegments()
            try? await writer.synchronize()
            try? await writer.close()
            await persistSegments(id, current)
            items[id]?.downloadedBytes = SegmentPlanner.downloadedBytes(current)
            throw error
        }
    }

    func persistSegments(_ id: UUID, _ segments: [DownloadSegment]) async {
        let bytes = SegmentPlanner.downloadedBytes(segments)
        do {
            try await deps.repository.replaceSegments(segments, for: id)
            try await deps.repository.saveProgress([DownloadProgressUpdate(downloadID: id, downloadedBytes: bytes, segments: segments)])
        } catch {
            NexusLog.download.error("cannot persist progress: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: FTP

    private func runFTP(_ id: UUID) async throws {
        guard let item = items[id] else { return }
        let partial = TemporaryFileManager.partialURL(for: item.destinationURL)
        let creds = try AuthenticationManager(store: deps.secretStore).credentials(for: id)
        var offset: Int64 = FileManager.default.fileExists(atPath: partial.path) ? item.downloadedBytes : 0
        if let size = try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int64 {
            offset = min(offset, size)
        }
        let writer = try SparseFileWriter(url: partial, truncate: offset == 0)
        let box = ProgressBox()
        box.set(done: offset, total: item.totalBytes)
        running[id]?.progress = box
        let transfer = try await deps.ftpClient.retrieve(url: item.url, offset: offset, credentials: creds)
        let total = transfer.totalSize ?? item.totalBytes
        items[id]?.totalBytes = total
        if items[id]?.status == .connecting {
            try await transition(id, to: .downloading) { $0.startedAt = $0.startedAt ?? Date() }
        }
        let chain = RateLimiterChain([limiter(for: id), globalLimiter])
        var position = transfer.offset
        do {
            for try await chunk in transfer.body {
                try await chain.consume(chunk.count)
                try await writer.write(chunk, at: position)
                position += Int64(chunk.count)
                box.set(done: position, total: total)
            }
            try await writer.synchronize(full: true)
            try await writer.close()
        } catch {
            transfer.cancel()
            try? await writer.synchronize()
            try? await writer.close()
            items[id]?.downloadedBytes = position
            await persistSingleSegment(id, done: position, total: total)
            throw error
        }
        items[id]?.downloadedBytes = position
        if total == nil { items[id]?.totalBytes = position }
        await persistSingleSegment(id, done: position, total: total ?? position)
    }

    func persistSingleSegment(_ id: UUID, done: Int64, total: Int64?) async {
        guard let total, total > 0 else { return }
        await persistSegments(id, [DownloadSegment(downloadID: id, index: 0, start: 0, end: total - 1, downloaded: min(done, total))])
    }

    // MARK: Media (HLS / DASH)

    private func runMedia(_ id: UUID) async throws {
        guard let item = items[id] else { return }
        guard let handler = deps.mediaHandlers.first(where: { $0.canHandle(item.kind) }) else {
            throw NexusError.unsupported("no handler for \(item.kind.rawValue) media")
        }
        let work = mediaWorkingDirectory(id)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let partial = TemporaryFileManager.partialURL(for: item.destinationURL)
        let box = ProgressBox()
        running[id]?.progress = box
        try await transition(id, to: .downloading) { $0.startedAt = $0.startedAt ?? Date() }
        let headers = (try? await deps.repository.fetchHeaders(for: id)) ?? []
        let chain = RateLimiterChain([limiter(for: id), globalLimiter])
        let reachability = deps.reachability
        if let siteHandler = handler as? any SiteMediaDownloadHandling {
            // Site downloads run in a separate engine process; cookies go to it through a 0600
            // file the handler deletes on every path (never argv or logs).
            let cookies = item.hasCookies ? try CookieManager(store: deps.secretStore).cookies(for: id) : nil
            // Its --limit-rate: the item's limit or its share of the global one (see
            // DownloadManager+SiteLimits.swift); site videos already running with a larger share restart.
            let limit = siteRateLimit(for: id)
            siteRateLimits[id] = limit ?? 0
            await reapplySiteLimits(except: id, onlyStricter: true)
            var runItem = item
            runItem.speedLimit = limit
            try await siteHandler.download(item: runItem, headers: headers, cookies: cookies, workingDirectory: work,
                                           outputURL: partial) { done, total in
                box.set(done: done, total: total)
            }
        } else {
            try await MediaThrottle.$isOnline.withValue({ reachability?.isSatisfied ?? true }) {
            try await MediaThrottle.$consume.withValue({ bytes in try await chain.consume(bytes) }) {
                try await handler.download(item: item, headers: headers, workingDirectory: work, outputURL: partial) { done, total in
                    box.set(done: done, total: total)
                }
            }
            }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int64) ?? box.value.done
        items[id]?.totalBytes = size
        items[id]?.downloadedBytes = size
    }

    // MARK: Completion

    private func complete(_ id: UUID) async throws {
        try await transition(id, to: .verifying)
        guard let item = items[id] else { return }
        let partial = TemporaryFileManager.partialURL(for: item.destinationURL)
        let attributes = try FileManager.default.attributesOfItem(atPath: partial.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        if let expected = item.totalBytes, expected != size {
            throw NexusError.sizeMismatch(expected: expected, actual: size)
        }
        var hash: String?
        if settings.downloads.computeSHA256OnCompletion || item.expectedSHA256 != nil {
            let digest = try await deps.hasher.sha256(of: partial, progress: nil)
            hash = digest
            if let expected = item.expectedSHA256, expected.lowercased() != digest {
                items[id]?.actualSHA256 = digest
                throw NexusError.checksumMismatch(expected: expected, actual: digest)
            }
        }
        let final = try await deps.files.finalize(partial: partial, to: item.destinationURL,
                                                  policy: settings.general.fileConflictPolicy)
        QuarantineMarker.mark(final)
        let workDir = mediaWorkingDirectory(id)
        if FileManager.default.fileExists(atPath: workDir.path) {
            try? FileManager.default.removeItem(at: workDir)
        }
        try await transition(id, to: .completed) {
            $0.fileName = final.lastPathComponent
            $0.downloadedBytes = size
            $0.totalBytes = size
            $0.actualSHA256 = hash
            $0.completedAt = Date()
            $0.errorMessage = nil
        }
        if let done = items[id] {
            broadcaster.send(.progress([DownloadProgressSnapshot(
                id: id, status: .completed, downloadedBytes: size, totalBytes: size, bytesPerSecond: 0,
                eta: nil, activeConnections: 0, segments: [])]))
            NexusLog.download.info("completed \(done.fileName, privacy: .private) (\(size, privacy: .public) bytes)")
        }
    }
}
