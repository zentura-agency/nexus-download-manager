# Architecture

Nexus Download Manager is a single native macOS process (plus a tiny native-messaging helper and a Safari app extension), written in Swift 6 with strict concurrency checking, SwiftUI for presentation, SQLite (GRDB) for persistence and libtorrent-rasterbar for BitTorrent.

## Module map

```
                         ┌─────────────────────────────────────────────┐
                         │ NexusDownloadManager (executable)           │
                         │  AppBootstrap · DependencyContainer         │
                         │  ApplicationLifecycleManager · AppDelegate  │
                         │  SparkleUpdater · URL/document routing      │
                         └──────┬──────────────────────────────────────┘
                                │ builds AppServices (protocols only)
   ┌────────────────────────────┼──────────────────────────────────────────────┐
   ▼                            ▼                                              ▼
┌────────┐   ┌──────────────────────────┐   ┌──────────────┐   ┌───────────────────────┐
│NexusUI │   │ NexusDownloadEngine      │   │ NexusTorrent │   │ NexusBrowserBridge    │
│SwiftUI │   │ DownloadManager (actor)  │   │ TorrentMgr   │   │ IPCServer · Manager   │
│views + │   │ Coordinator · Workers    │   │ (actor)      │   │ NativeMessagingCodec  │
│VMs     │   │ Queue · Scheduler        │   │ TorrentParser│   │ ManifestInstaller     │
└───┬────┘   └──┬─────────────┬─────────┘   └──────┬───────┘   └──────────┬────────────┘
    │           │             │                    │                      │
    │      ┌────▼──────┐ ┌────▼─────────┐  ┌───────▼────────┐   ┌─────────▼──────────┐
    │      │Networking │ │ FileSystem   │  │CLibtorrentBridge│   │ NexusNativeHost    │
    │      │HTTPClient │ │ SparseWriter │  │ C ABI over      │   │ (executable, stdio │
    │      │FTPClient  │ │ Hashing, ZIP │  │ libtorrent 2.0  │   │  ⇄ Unix socket)    │
    │      │Keychain   │ │ Locations    │  └─────────────────┘   └────────────────────┘
    │      └───────────┘ └──────────────┘
    │      ┌───────────┐ ┌──────────────────┐
    │      │NexusMedia │ │ NexusPersistence │  GRDB · migrations · repositories
    │      │HLS / DASH │ │ SQLite (WAL)     │
    │      └───────────┘ └──────────────────┘
    ▼
┌──────────────────────────────────────────────────────────────────────────────────┐
│ NexusCore — domain models, state machine, protocols (repositories, engines,       │
│ services), validation (URL, path, filename), SegmentPlanner, RetryPolicy,          │
│ RateLimiter, SpeedMeter, EventBroadcaster, AppPaths, SettingsService, errors       │
└──────────────────────────────────────────────────────────────────────────────────┘
```

Dependency rule: **every module depends on `NexusCore`; nothing depends on `NexusUI` or the executable.** Infrastructure modules never import each other except where a strict layering exists (`NexusDownloadEngine` → `NexusNetworking`, `NexusFileSystem`). Persistence is reached only through the repository protocols in Core, so engines are testable with in-memory repositories.

| Layer | Modules | Responsibility |
|---|---|---|
| Presentation | `NexusUI` | SwiftUI scenes, views, small per-screen view models, theme, notifications. Depends only on `NexusCore.AppServices`. |
| Application | `NexusDownloadManager` (executable) | Composition root: builds concrete services, lifecycle (launch, quit, sleep/wake), URL scheme and document handling, smoke test. |
| Domain | `NexusCore` | Models, invariants, state machine, protocols, pure algorithms. No I/O except `AppPaths` directory creation and Keychain-free utilities. |
| Infrastructure | `NexusPersistence`, `NexusNetworking`, `NexusFileSystem`, `NexusDownloadEngine`, `NexusTorrent`, `CLibtorrentBridge`, `NexusMedia`, `NexusBrowserBridge` | Concrete implementations of Core protocols. |
| Helpers | `NexusNativeHost`, Safari appex, `nexus-bench` | Browser native messaging host, Safari Web Extension handler, benchmarks. |

## Concurrency model

- **Actors own mutable state.** `DownloadManager`, each `DownloadCoordinator`, `TorrentManager`, `SettingsService`, `RateLimiter`, `SparseFileWriter` and `IPCServer` are actors. There is no global mutable state.
- **Bounded concurrency.** A global connection budget (`settings.resources.maxTotalHTTPConnections`, default 32) caps HTTP connections across all downloads; queues cap simultaneous downloads; libtorrent caps peers/connections (`connections_limit`, per-torrent limits).
- **Backpressure.** The HTTP stream suspends its `URLSessionDataTask` when the consumer falls behind a high-water mark, so memory stays bounded at any line speed.
- **Events, not polling, for the UI.** Engines publish `AsyncStream`s through `EventBroadcaster` (multicast, bounded buffers). Progress is throttled to ≤ 4 Hz and batched into one event for all active downloads. The UI applies snapshots to an id-keyed store on the main actor.
- **Cancellation** is cooperative everywhere: pausing a download cancels its worker tasks, which cancel their URLSession tasks; the rate limiter refunds reservations on cancellation.
- **libtorrent threads** are owned by libtorrent. The Swift side blocks one dedicated thread in `wait_for_alert` (no busy loop) and hops alerts onto the `TorrentManager` actor.

## Key flows

### HTTP download

1. `add()` validates the URL (`URLValidator`), moves credentials and cookies to the Keychain, probes the resource (HEAD, then `Range: bytes=0-0` GET), picks a safe file name (`Content-Disposition` → URL → fallback, sanitized) and a category/destination, then persists the record and queues it.
2. The queue manager starts it when the queue, the global limit and the connection budget allow.
3. The coordinator plans segments (`SegmentPlanner`), preallocates a sparse `.nexuspart` file and starts workers. Each worker streams one byte range with `Range` + `If-Range`; responses are validated (`206`, exact `Content-Range`, unchanged validators).
4. Chunks are clamped to the segment's authoritative bounds and written with `pwrite` at exact offsets, so dynamic splitting can never cause overlapping writes.
5. Progress is persisted in batched transactions every 2 s (and on pause/quit) only after the bytes are written, so recovery after an app crash never claims bytes that weren't written. After a power loss, data written but not yet flushed by macOS can be lost; partial files are only fsynced when a transfer stops, and the restart size check cannot detect that case (the file is preallocated). The final SHA-256 (on by default) catches it at completion.
6. On completion: fsync, size check, optional SHA-256, atomic rename honoring the conflict policy (rename by default, never overwrite silently).

### Torrent

`TorrentManager` validates input (`MagnetLinkParser`, `TorrentParser` with depth/size limits and path validation), adds it to the libtorrent session through the C bridge, persists metadata and fast-resume blobs under `Torrents/` (referenced from SQLite), runs a 1 Hz stats loop, enforces seeding policies, and saves resume data periodically and on shutdown so restarts never re-download verified pieces.

### Browser capture

Extension → native messaging (stdio, length-prefixed JSON) → `nexus-native-host` → Unix socket (`~/Library/Application Support/NexusDownloadManager/IPC/nexus.sock`, mode 0600, peer UID checked) → `BrowserIntegrationManager` policy (enabled, filters, size) → `BrowserRequestRouting`: streams and media picked with the in-page button open the media pop-up (quality list), other captures open the IDM-style "Download File Info" pop-up (or are added directly when that's turned off), and `nexusdm://` requests always need confirmation. When Nexus declines or is unreachable, the extension leaves the browser's own download untouched. At launch Nexus registers its host with every detected Chromium-family browser and Firefox edition.

## Architecture decisions

| # | Decision | Alternatives considered | Consequences |
|---|---|---|---|
| ADR-1 | **SwiftPM-only build**, app bundle assembled by `scripts/build-app.sh`. | Xcode project. | Works with Command Line Tools only (no Xcode on the build machine). No asset catalogs/XIBs: the icon is generated `.icns`, colors are semantic `NSColor`s defined in code. Universal binaries aren't possible without Xcode's build system, so releases are arm64 only. |
| ADR-2 | **libtorrent-rasterbar 2.0.15** (BSD-3), statically linked through a C ABI bridge. | librqbit (Rust, Apache-2.0) via C ABI; a pure-Swift implementation. | libtorrent is the most complete maintained engine (v1/v2/hybrid, DHT, PEX, LSD, uTP, private torrents, fast-resume) and powers qBittorrent and Deluge. A C ABI keeps C++ exceptions and types out of Swift. Static linking (plus static OpenSSL 3.5 LTS) means no external dylibs in the bundle. Cost: about 25 MB of binary and a vendor build step (`scripts/build-vendor.sh`, versions and checksums pinned). |
| ADR-3 | **GRDB 7 over SQLite in WAL mode**, append-only migrations, repositories behind Core protocols. | Core Data, SwiftData, raw SQLite. | Explicit schema the spec requires (named tables, FKs, indexes). GRDB's `DatabasePool` allows concurrent reads during writes. Core models stay persistence-agnostic. |
| ADR-4 | **Large torrent blobs on disk**, references in SQLite. | BLOBs in SQLite. | Keeps the database small and fast to back up; resume files are written atomically with 0600 permissions. |
| ADR-5 | **URLSession data tasks with a delegate** for HTTP. | `URLSession.bytes`, SwiftNIO, raw sockets. | Native TLS, proxies, HTTP/2, no extra dependency. The delegate gives chunked delivery and task suspension for backpressure. |
| ADR-6 | **Custom minimal FTP client on Network.framework.** | URLSession FTP (deprecated or removed), libcurl. | Passive mode and REST resume, single connection per file. No extra dependency. |
| ADR-7 | **Native messaging host plus Unix domain socket** for Chromium-family browsers and Firefox; **app extension plus `nexusdm://` URL** for Safari. | Loopback HTTP server; WebSocket. | The browser bridge opens no TCP listener (the BitTorrent session does listen for peers, as any torrent client must). The socket is user-only (directory 0700, socket 0600, `getpeereid` check). Safari's sandboxed extension can't reach the socket, so it hands requests to the app through the URL scheme; cookies are never passed that way. |
| ADR-8 | **In-process engine, menu bar residency.** | Separate launchd daemon. | Simpler and safer (no privileged helper). Downloads keep running with the window closed. Quitting stops transfers; they're stored as queued (auto-resume, the default) or paused and continue at the next launch (optionally at login). |
| ADR-9 | **Sparkle 2 optional and off by default.** | No updater; mandatory updater. | The app is fully functional without an update server. Sparkle activates only when a feed URL and EdDSA key are configured at build time *and* the user enables update checks. |
| ADR-10 | **Media: refuse anything encrypted.** | Clear-key AES-128 support. | Any HLS `EXT-X-KEY` other than `NONE`, or any DASH `ContentProtection`, is rejected. This guarantees the app never bypasses access controls, at the cost of not supporting some technically unprotected AES-128 streams. DASH audio and video are muxed natively with AVFoundation (no ffmpeg). |

## Error handling

All modules throw `NexusError` (or errors that `NexusError.wrap` maps). Each case knows whether it's retryable. Engines record failures on the item (`errorMessage`, status `failed`) and in history. The UI surfaces every service error in a banner and logs it with `os.Logger` (`subsystem com.nexusdm.NexusDownloadManager`). Errors are never swallowed silently.

## Persistence and recovery behavior

| Operation | Success | Failure | Cancellation | Retry | Persistence | Recovery |
|---|---|---|---|---|---|---|
| HTTP segment | bytes written at offset | per-segment retry with backoff, then download fails | worker stops, progress flushed | `RetryPolicy` (default 5, exp. backoff, Retry-After) | batched every 2 s + on pause | resume from persisted `downloaded` |
| Download completion | atomic rename | `failed` with reason, partial kept | n/a | user retry | status + hash | `verifying` → re-run completion |
| Torrent | libtorrent alerts | `error` state + message | pause | libtorrent internal + reannounce | resume data every 5 min, on pause/finish/quit | add from resume data; no re-download |
| Settings change | persisted then broadcast | error shown, value not applied | n/a | n/a | `application_settings` rows | load at launch |
| DB restore | contents replaced via backup API | original untouched | n/a | n/a | n/a | migrations re-run |
