# Download engine

The download engine handles HTTP(S), FTP and HLS/DASH media downloads. BitTorrent is a separate engine (see [BITTORRENT_ENGINE.md](BITTORRENT_ENGINE.md)).

| Module | Main types |
|---|---|
| `Sources/NexusDownloadEngine` | `DownloadManager` (actor; `+Execution`, `+Progress`), `DownloadCoordinator`, `TransferContext`, `ConnectionBudget`, `QueueSelector`, `DownloadScheduler`, `SystemPowerController`, `DownloadRecoveryManager` |
| `Sources/NexusNetworking` | `HTTPClient` (+ `Probe`), `HTTPResponseValidator`, `HTTPRedirectPolicy`, `HTTPHeaderManager`, `BackpressureGate`, `FTPClient`, `NetworkReachabilityMonitor`, `KeychainSecretStore`, `AuthenticationManager`, `CookieManager` |
| `Sources/NexusFileSystem` | `SparseFileWriter`, `FileManagerService`, `DownloadLocationManager`, `TemporaryFileManager`, `HashingService` |
| `Sources/NexusCore` | `DownloadStatus` / `DownloadStateMachine`, `SegmentPlanner`, `ContentRange`, `RetryPolicy`, `RateLimiter`, `URLValidator`, `FilenameSanitizer`, `CategoryClassifier` |
| `Sources/NexusMedia` | `HLSDownloadHandler`, `DASHDownloadHandler`, parsers, `MediaMuxer` |

## Defaults that matter

From `Sources/NexusCore/Models/AppSettings.swift`. `AppSettings.sanitized()` clamps every value to the range shown.

| Setting | Default | Range |
|---|---|---|
| `downloads.connectionsPerDownload` | 8 | 1–32 |
| `downloads.maxConcurrentDownloads` | 4 | 1–32 |
| `downloads.minimumSegmentSize` | 1 MiB | ≥ 64 KiB |
| `downloads.globalSpeedLimit` | 0 (unlimited) | ≥ 0 |
| `downloads.maxRetries` | 5 | 0–50 |
| `downloads.retryBaseDelaySeconds` | 2 | not clamped |
| `downloads.connectionTimeoutSeconds` | 30 | 5–600 |
| `downloads.adaptiveConnections` | on | |
| `downloads.computeSHA256OnCompletion` | on | |
| `downloads.userAgent` | `NexusDownloadManager/1.0` | |
| `downloads.allowInsecureRedirects` | off | |
| `downloads.detectDuplicates` | on | |
| `general.fileConflictPolicy` | `rename` | `rename`, `overwrite`, `fail` |
| `general.organizeByCategory` | on | |
| `general.autoResumeOnLaunch` | on | |
| `resources.maxTotalHTTPConnections` | 32 | 1–256 |
| `resources.writeBufferSize` | 1 MiB | 64 KiB–16 MiB |
| `resources.progressPersistInterval` | 2 s | 0.5–30 s |

## Adding a download

`DownloadManager.add(_:)`:

1. **Validation.** `URLValidator.validate` accepts only `http`, `https` and `ftp` with a valid host (max 253 characters) and port (1–65535). `validateDownloadURL`, used for typed input, also rejects empty input, input over 32 KiB and control characters, and adds `https://` when there's no scheme.
2. **Secrets to the Keychain.** User-info is stripped from the URL (`URLValidator.extractCredentials`). Credentials from the request or the URL are stored with `AuthenticationManager` under the new download's id. Cookies go to `CookieManager` after a header-injection check. SQLite only records `has_credentials` / `has_cookies`.
3. **Duplicates.** When `detectDuplicates` is on and the request doesn't set `allowDuplicate`, an existing non-cancelled download with the same URL throws `NexusError.duplicate`. Browser requests always set `allowDuplicate`.
4. **Headers.** Sensitive headers and headers that fail `HTTPHeaderManager.isSafe` (CR/LF injection, hop-by-hop, transport-owned and conditional headers) are dropped.
5. **Probe** (HTTP and FTP only), described in the next section. If the probe fails with a retryable error, the download is added anyway. A non-retryable error (for example 404 or an insecure redirect) deletes the secrets and throws.
6. **Naming.** Order of preference: the request's file name, then `Content-Disposition` (`filename*` then `filename`, RFC 6266/5987), then the last path component of the final URL, then `download`. The result goes through `FilenameSanitizer.sanitize`, and an extension is added from the MIME type only when the name has none.
7. **Category.** The request's category, else classification by extension (`CategoryClassifier`; `.tar.gz`/`.tar.xz`/`.tar.bz2` count as `tar`), else by MIME type, else *Others*.
8. **Destination directory** (`DownloadLocationManager.resolveDirectory`): an explicit directory, else the category's custom directory, else `<default>/<Category name>` when `organizeByCategory` is on, else the default directory (`~/Downloads` when unset). The directory must be absolute and writable, and is created if missing.
9. **Conflict policy** (`resolveFileURL`): a name counts as taken if the file exists, is a symlink, has a `.nexuspart`, or belongs to another unfinished download in the same directory. `rename` picks `name (n).ext`, `fail` throws `fileExists`, `overwrite` keeps the name. The policy is applied again atomically at completion.
10. **Free space.** When the size is known, the volume must have at least that much available (`volumeAvailableCapacityForImportantUsage`). Unknown capacity passes.
11. The record is inserted with status `created`, headers are stored, and the item moves to `queued` (or to `paused` if `startImmediately` is false).

`addBatch` adds requests one by one. It returns the ones that succeeded and throws only if all of them fail.

### Probe

`HTTPClient.probe` never downloads the body:

1. Sends `HEAD`. The result is used as-is only when it has a length **and** says `Accept-Ranges: none`.
2. Otherwise (HEAD failed, 405, no length, or ranges claimed) sends `GET` with `Range: bytes=0-0` and cancels after the response head.
   - `206`: ranges are supported, and the size comes from the `Content-Range` total.
   - `416`: treated as an empty resource with ranges.
   - `200`: ranges are ignored. `Accept-Ranges` alone is only a hint.
3. ETag, Last-Modified, MIME type and the suggested file name are merged from both responses.

Cancellation, insecure redirects, too many redirects, unsupported schemes and invalid URLs on the HEAD request abort the probe immediately.

## State machine

`Sources/NexusCore/Models/DownloadStatus.swift`. Every status change goes through `DownloadStateMachine.validate`, and a transition to the same state is rejected.

| From | Allowed to |
|---|---|
| `created` | queued, connecting, paused, failed, cancelled |
| `queued` | connecting, paused, failed, cancelled |
| `connecting` | downloading, verifying, pausing, paused, queued, failed, cancelled |
| `downloading` | connecting, pausing, paused, queued, verifying, failed, cancelled |
| `pausing` | paused, failed, cancelled |
| `paused` | resuming, queued, failed, cancelled |
| `resuming` | connecting, downloading, queued, paused, failed, cancelled |
| `verifying` | completed, failed, cancelled |
| `completed` | verifying, queued |
| `failed` | queued, resuming, connecting, cancelled |
| `cancelled` | queued |

Typical paths:

- Normal: `created → queued → connecting → downloading → verifying → completed`
- Pause and resume: `downloading → pausing → paused → resuming → queued → …`
- Retry: `failed`/`cancelled → queued`, with `retry_count + 1` and the error cleared.
- Stopping a queue: running items go to `queued`.

`isActive` is true for connecting, downloading, pausing, resuming and verifying.

## Execution

`QueueSelector.itemsToStart` picks `queued` items in running queues, sorted by priority (high first), then queue position, then creation date. It respects the global `maxConcurrentDownloads` and each queue's `max_concurrent`. `schedule()` runs after every state change, settings change and network restoration.

`execute(id)` moves the item to `connecting`, then runs `runHTTP`, `runFTP` or `runMedia`, then `complete`.

### HTTP segmentation

A transfer is **ranged** when the probe proved range support **and** the size is at least 2 × `minimumSegmentSize` (2 MiB by default). Otherwise it uses one connection.

**Planning** (`SegmentPlanner.plan`): the file is split into `min(maxConnections, size / minimumSegmentSize)` contiguous segments whose sizes differ by at most one byte. Persisted segments are reused when the partial file exists and the segments exactly tile the file. A non-ranged transfer restarts from byte 0. An unknown length becomes one open-ended segment whose end is fixed when the body ends.

**Partial file.** `<destination>.nexuspart` sits next to the destination, so finalizing is a same-volume rename. `SparseFileWriter` opens it with `O_RDWR | O_CREAT | O_NOFOLLOW` (a symlink planted at that path is refused, and the file must be regular). Ranged downloads are preallocated sparsely to the full size with `ftruncate`. Writes use `pwrite` at exact offsets, looping over short writes and `EINTR`. The writer actor runs on its own serial dispatch queue, so blocking I/O stays off the cooperative pool.

**Claim, write, commit** (`DownloadCoordinator`). The coordinator owns the segment table, and each segment has at most one worker. For every chunk a worker:

1. waits for the rate limiters,
2. calls `claim(index, count)`, which returns the offset and how many bytes still fit before the segment's *current* end,
3. `pwrite`s only those bytes,
4. calls `commit`, which adds them to `segment.downloaded`.

If a split shrank the segment, the claim returns fewer bytes than the chunk. The worker writes what fits, cancels its stream and stops. Two workers therefore never write the same byte, and `downloaded` only counts bytes that were written.

**Dynamic splitting.** When the target connection count allows another worker and no idle segment is left, `SegmentPlanner.splitCandidate` picks the active segment with the most remaining bytes (computed from *claimed* offsets, so in-flight writes are never split). It splits at the midpoint of the remaining range, but only if the new half is at least `max(64 KiB, minimumSegmentSize / 2)`. The running worker keeps the first half and a new worker with a fresh segment index takes the second.

**Adaptive connections** (when `adaptiveConnections` is on and the transfer is ranged):

- Start with `min(maxConnections, 4)` workers.
- Every 3 s, compare throughput with the previous 3 s interval. If it improved by at least 10 % (or the previous interval measured zero), the target grows by one, up to `maxConnections`.
- After a `429` or `503`, growth stops for the rest of the run and the target drops to `max(1, min(target, active − 1))`. Network errors while more than 2 connections are active also stop growth.

With adaptive off, the target is `maxConnections` from the start.

### Range validation

Each worker request carries `Range: bytes=<next>-<end>` and `If-Range` (the strong ETag, else Last-Modified; weak ETags are never used). `HTTPResponseValidator.validate` then requires:

| Check | On failure |
|---|---|
| Status `206` for a ranged request | `200` → see below; anything else → `httpStatus` |
| `Content-Range` present, parseable, `start` = requested start, `end` ≤ requested end, `end` < total | `invalidContentRange` |
| `Content-Range` total equals the size captured when the download started | `resourceChanged` |
| `Content-Length` equals `end − start + 1` | `invalidContentRange` |
| ETag / Last-Modified equal the captured validators (when both sides have one) | `resourceChanged` |
| Non-ranged request: 2xx other than 206, and `Content-Length` equals the expected size | `httpStatus` / `resourceChanged` |

### When the server ignores ranges

A `200` answer to a ranged request is checked against the captured validators first. If they differ, the resource changed (next section). Otherwise the server ignored `Range` (`TransferSignal.rangeIgnored`). The engine then sets `supports_ranges = 0`, deletes the partial file and segments (keeping the validators), and restarts with a single connection. This fallback happens at most once per run.

### When the resource changes

A `resourceChanged` error (different ETag, Last-Modified or size) makes the engine delete the partial file and segments, clear the validators, re-probe and start from byte 0. This happens at most once per run. A second change fails the download. A changed file is never mixed with old bytes.

### Retries and backoff

Retries happen per worker (per segment):

- **Retryable errors:** transport errors that are marked retryable (connection lost, cannot connect, …), timeouts, and HTTP 408, 425, 429, 500, 502, 503 and 504. Other HTTP errors (for example 404) fail immediately.
- **Policy** (`RetryPolicy`): `maxAttempts = downloads.maxRetries` (5), base delay `downloads.retryBaseDelaySeconds` (2 s), multiplier 2, cap 60 s, jitter 0.5. The delay is the capped exponential minus up to 50 % random jitter.
- **Retry-After:** on 429/503 the `Retry-After` header (seconds or HTTP-date) replaces the computed delay, capped at 60 s.
- **Progress resets the counter.** If a segment received bytes since the last failure, its attempt counter starts over, so long downloads on flaky links don't run out of retries.
- If a worker gives up, the whole download fails with that error. Committed progress is kept, so *Retry* resumes from it.

### Waiting for the network

The engine uses a `NetworkReachabilityMonitor` (`NWPathMonitor`). Before sleeping for a retry, a worker waits in 1 s steps while the path is unsatisfied. When the network comes back, the engine calls `schedule()` so queued downloads start.

The failure that led to the wait still counts as an attempt. Downloads that already failed aren't retried automatically when the network returns.

### Rate limiting

`RateLimiter` is a token bucket with reservation semantics. The caller deducts the bytes immediately (the bucket may go into debt) and sleeps until the debt is repaid. This keeps the long-run rate precise and queues concurrent callers fairly. Burst capacity is 0.5 s of traffic (at least 16 KiB). A cancelled wait refunds its reservation.

Every HTTP and FTP chunk passes a `RateLimiterChain`: first the download's own limiter (`speed_limit`, 0/null = unlimited), then the global limiter. The global limit is `downloads.globalSpeedLimit`, or the scheduler's override while a schedule with a bandwidth limit is active. Limits change live, and running transfers see the new rate on their next chunk.

### Global connection budget

`ConnectionBudget` is a FIFO slot pool of size `resources.maxTotalHTTPConnections` (32) shared by all HTTP downloads. A worker holds a slot for the whole life of its connection. Extra workers only take a slot if one is free right away (`tryAcquire`). The first worker of a download, or a download whose workers all finished, waits for one (`acquire`), so every download eventually gets at least one connection. Lowering the cap never interrupts running connections. URLSession's `httpMaximumConnectionsPerHost` is set to at least 32 so segmented downloads aren't throttled by the session.

FTP and media downloads don't use this budget.

### Backpressure

`HTTPClient` uses URLSession data tasks with a delegate. When the buffered body exceeds the high-water mark, the task is suspended. It resumes once the consumer has drained the buffer to the low-water mark. For download clients the marks are `max(8 MiB, 4 × writeBufferSize)` and `max(2 MiB, writeBufferSize)`. The session is ephemeral, with no URL cache, cookie storage or credential storage.

## Progress events and persistence

- A ticker runs every 250 ms (`progressInterval`) and sends **one** `.progress` event containing a snapshot of every running download: bytes, speed, ETA, active connections and segments. Events go out at most at 4 Hz, and the UI coalesces them again.
- Every `progressPersistInterval` (2 s) the committed segment tables of all running HTTP downloads are written in one `saveProgress` transaction (see [DATABASE.md](DATABASE.md#batched-progress-writes)).
- Segments and `downloaded_bytes` are also persisted whenever a transfer ends for any reason.
- FTP and media progress is shown live but persisted only when the transfer stops.

## Pause, resume, cancel, remove

| Action | Running download | Not running |
|---|---|---|
| `pause` | → `pausing`, cancel the task and wait for it to flush the file and persist segments, → `paused` | only from `queued`/`created` → `paused` |
| `resume` | — | `paused`/`failed` → `resuming` → `queued` (error cleared); `created` → `queued` |
| `cancel` | stop as above, → `cancelled`, delete the partial file, media working directory and segments | same |
| `retry` | — | `failed`/`cancelled` → `queued`, `retry_count + 1` |
| `remove(deleteFile:)` | stop, delete partial data, delete the record, delete the Keychain secrets | same; with `deleteFile`, a **completed** file is moved to the Trash (permanent delete only if the Trash isn't available) |

Cancellation is cooperative: cancelling a worker cancels its URLSession task. `move` and `rename` require the download to be stopped. They move or rename the completed file, or the `.nexuspart` for an unfinished download.

## Completion

`complete(id)`:

1. → `verifying`.
2. The partial file's size must equal `total_bytes` when known (`sizeMismatch`). The HTTP path has already done `F_FULLFSYNC` and truncated the file to the exact size.
3. SHA-256 is computed when `computeSHA256OnCompletion` is on or an expected hash was given. A mismatch with `expected_sha256` fails the download (`checksumMismatch`) and keeps the partial file.
4. `FileManagerService.finalize`: `F_FULLFSYNC` the partial file, then move it with `renamex_np`:
   - `rename` policy: `RENAME_EXCL` on `name (n).ext`, retrying up to 64 names if it loses a race.
   - `fail`: `RENAME_EXCL`.
   - `overwrite`: a plain rename.
   - Across volumes: copy to a hidden staging file, fsync, then exclusive rename.
   - Finally the directory is fsynced.
5. The media working directory is removed, and the item becomes `completed` with its final name, size, hash and `completed_at`.

## Crash and restart recovery

At `start()`, `DownloadRecoveryManager` reloads every download:

| Persisted status | Restored as |
|---|---|
| connecting, downloading, resuming, queued | `queued` if `autoResumeOnLaunch` (default), else `paused` |
| pausing | `paused` |
| verifying | `queued` (completion runs again) |
| created, paused, completed, failed, cancelled | unchanged |

For unfinished downloads that have segments:

- If the partial file is missing, the segments are cleared.
- Each segment's `downloaded` is clamped to `fileSize − start`.
- `downloaded_bytes` is recomputed from the segments.

An HTTP download with a byte count but no segments is reset to 0.

**Limitation:** the clamp protects against a missing or short partial file. It doesn't detect lost writes after a kernel panic or power loss. Ranged partials are preallocated to the full size, and data written with `pwrite` is only fsynced when the transfer stops or completes. After an app crash the OS still has the written data, so nothing is lost. After a power loss, segments may claim bytes that never reached the disk. The completion size check doesn't catch this. Only an `expected_sha256` would, and a computed SHA-256 without an expected value is informational only.

## Shutdown

`DependencyContainer.shutdown()` runs when the app quits (`applicationShouldTerminate` returns `.terminateLater` until it finishes). It stops the scheduler, the browser IPC listener, the download engine and the torrent engine, in that order.

`DownloadManager.shutdown()` stops every running transfer the same way as a pause: the task is cancelled, the file is synced and closed, and segments are persisted. Each item is then stored as `queued` when `autoResumeOnLaunch` is on (so it resumes at the next launch) or as `paused` otherwise. Sleep and wake are only logged. Connections dropped by sleep are handled by the normal retry and reachability logic.

## FTP

`FTPClient` (Network.framework) is a minimal RFC 959 client:

- Passive mode only: `EPSV`, falling back to `PASV`. The data connection always goes to the control connection's host; the address in a `PASV` reply is ignored.
- Binary transfers (`TYPE I`). `SIZE` gives the total, and `REST <offset>` resumes.
- Credentials come from the request, then the URL user-info (moved to the Keychain at add time), then anonymous (`anonymous` / `anonymous@`).
- One control connection and one data connection per download. FTP is never segmented.

The engine resumes FTP from `min(downloaded_bytes, partial file size)`. If the server refuses `REST` for a non-zero offset, the transfer fails with `rangeNotSupported`.

Limitations:

- Plain FTP only. There's no FTPS, so credentials and data travel unencrypted.
- The engine has no automatic retry loop for FTP. A dropped transfer fails, and *Retry* resumes with `REST`.
- The FTP client uses its own defaults (30 s timeout, 60 s data timeout), not the user's proxy or timeout settings.
- FTP connections aren't counted in the HTTP connection budget, but they do obey the speed limits.

## HLS and DASH

Media downloads (`kind = hls` / `dash`) are handed to the media handlers in `Sources/NexusMedia`. They run in a private working directory, `<data root>/Temp/media-<id>/` (`0700`), and write their result to the same `.nexuspart`, so completion (size, SHA-256, atomic rename) is the same as for HTTP.

| Aspect | Behavior |
|---|---|
| Manifests | fetched again at download time, at most 5 MiB; http/https only |
| Limits | 50,000 segments per track, 1,000 HLS variants, 500,000 DASH XML elements |
| Concurrency | 4 segments in parallel (configurable 1–16 in code; the app uses the default) |
| Retries | per segment: 3 attempts, 1 s base delay, 10 s cap |
| Resume | each segment is downloaded to `<name>.part` and renamed only when complete, so completed segments are skipped on the next attempt |
| HLS output | MPEG-TS segments are concatenated. fMP4 writes the `EXT-X-MAP` init section, then the segments. A separate fMP4 audio rendition is muxed. For TS, the audio rendition is saved next to the video as `<name>.audio.<ext>`, because AVFoundation can't remux TS. |
| DASH output | SegmentTemplate, SegmentTimeline, SegmentList and SegmentBase are supported. Video and audio tracks are concatenated per track and muxed into one MP4 with AVFoundation passthrough (no re-encoding). If muxing fails, `<name>.video.mp4` and `<name>.audio.m4a` (`.webm` for WebM) are kept and the error names them. |
| Live streams | rejected (`unsupported("live streams")`): HLS without `EXT-X-ENDLIST` that isn't `PLAYLIST-TYPE:VOD`, and DASH `type="dynamic"` |

**DRM and encryption refusal** (ARCHITECTURE ADR-10). Protected streams are refused, never decrypted:

- HLS: any `EXT-X-KEY` or `EXT-X-SESSION-KEY` whose `METHOD` isn't `NONE`, or whose URI starts with `skd:` (FairPlay), throws `protectedContent`. This includes AES-128, SAMPLE-AES and SAMPLE-AES-CTR. Keys are never fetched, and the check runs before any segment is downloaded.
- DASH: any `ContentProtection` element anywhere in the MPD throws `protectedContent`.

As a result, technically unprotected AES-128 streams aren't supported either.

Limitations of the media path:

- Media requests use a separate `HTTPClient` with the default configuration. The user's proxy, user agent and timeout settings, the speed limits and the connection budget don't apply to them.
- The handlers receive the stored headers, but not the Keychain credentials or cookies.

## Scheduler

`Scheduler/DownloadScheduler.swift` (actor). Schedules are stored in `download_schedules`.

- **Occurrences.** An occurrence starts at `start_minute` on the weekdays set in `weekday_mask`, or on `one_shot_date` when the mask is 0. Windows may cross midnight: today's and yesterday's occurrences are both checked.
- **Window start.** The schedule's queue (or the default queue) is started with `engine.startQueue`. Its `bandwidth_limit`, if any, becomes the engine's global speed-limit override. `last_run_at` is saved so an occurrence runs only once.
- **With `stop_minute`.** The window ends at that time: the queue is stopped (running items go to `queued`) and the override is cleared, unless another active window still has a bandwidth limit. If the app starts in the middle of a window, the window begins then.
- **Without `stop_minute`.** The occurrence only fires within 60 s of its start time; if the app wasn't running then, it's skipped. The window ends when its queue drains.
- **Drain and post-completion action.** A queue counts as drained when it has no `queued` or active items (paused and failed items don't count). If the schedule has a post-completion action (`quitApplication`, `sleep`, `shutdown`), a `confirmationRequired` event with a 60 s deadline goes to the UI. The user can confirm (it runs now) or cancel. If nobody answers before the deadline, the action runs.
- **Power actions** run `osascript -e 'tell application "System Events" to sleep'` / `… to shut down`. macOS asks once for Automation permission. System Events' shut down still lets other apps cancel.
- **Loop timing.** The scheduler sleeps until the next start, window end or confirmation deadline, at most 30 s (5 s while waiting for a queue to drain).

Limitation: a schedule's bandwidth limit applies only to the HTTP/FTP engine. The torrent engine has its own `setGlobalDownloadLimitOverride`, but the scheduler doesn't call it.

## Other limitations

- No protection against requests to private or loopback addresses: any valid http/https/ftp host is accepted.
- `TemporaryFileManager.removeOrphanedPartials` and `purgeStaleTemporaryItems` exist and are tested, but the app doesn't call them. Orphaned `.nexuspart` files and stale `Temp/` entries are never cleaned up automatically.

## Benchmarks

`nexus-bench` (`Sources/NexusBench/main.swift`) serves an in-memory file from `LocalHTTPServer` on loopback and downloads it with the real `DownloadManager`. It uses an in-memory database and a temporary directory, turns adaptive connections and completion hashing off, and checks the SHA-256 of every run itself. It never touches your real data folder or the network.

```bash
# 256 MiB, 1/4/8/16 connections, unthrottled (defaults)
swift run -c release nexus-bench

# 32 MiB, server limited to 4 MiB/s per connection
swift run -c release nexus-bench --size 32 --connections 1,4,8 --throttle 4096

# SQLite: 10,000 inserts (one transaction each), then one batched progress update
swift run -c release nexus-bench --mode db --rows 10000
```

Options: `--size MiB` (default 256), `--connections list` (default `1,4,8,16`), `--throttle KiB/s` per server connection, `--mode http|db`, `--rows n` (default 10000). The HTTP table reports seconds, MB/s (10⁶ bytes), peak RSS, mean CPU % and whether the SHA-256 matched.

Results on the development Mac (Apple silicon; your numbers will vary):

| Scenario | Connections | Throughput |
|---|---|---|
| 256 MiB, loopback, unthrottled | 1 / 4 / 8 / 16 | ~770–825 MB/s for all counts. Loopback has no per-connection bottleneck, so more connections don't help. |
| 32 MiB, server limited to 4 MiB/s per connection | 1 | 4.1 MB/s |
| | 4 | 16.0 MB/s |
| | 8 | 29.3 MB/s |

| Database operation | Result |
|---|---|
| 10,000 download inserts (one transaction each) | 2.08 s |
| Batched progress update (`saveProgress`, 4 segments per download) | ~56,700 downloads/s in one transaction |

The throttled run shows the point of segmentation: against a server that limits each connection, throughput scales close to linearly with the number of connections (8 × 4 MiB/s would be 33.6 MB/s).
