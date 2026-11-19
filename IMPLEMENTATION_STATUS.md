# Implementation status — 1.0.0

Status levels: **Not started** · **In progress** · **Implemented** (code exists) · **Tested** (automated tests cover it) · **Verified** (acceptance tests pass end to end on real components: loopback servers or swarms, the built app bundle, or the DMG).

| Area | Feature | Status | Evidence |
|---|---|---|---|
| App | Native arm64 launch, macOS 14+ | Verified | Bundle `lipo` arm64, `minos 14.0`; GUI launch from the bundle; `--smoke-test` in the release pipeline |
| App | Light / Dark / System themes | Tested | `ThemeAndSettingsTests`; light vs dark render-luminance tests in `RenderTests` |
| App | Menu bar extra, keep running when the window closes | Implemented | `NexusMainScenes`; no UI automation available without Xcode |
| HTTP | Single- and multi-connection downloads | Verified | `HTTPTransferTests` over a loopback server, SHA-256 compared |
| HTTP | Range detection, 206 / `Content-Range` / `If-Range` validation | Verified | `HTTPTransferTests`, `NexusNetworkingTests` |
| HTTP | Fallback when the server ignores Range | Verified | `rangeIgnored` test |
| HTTP | Dynamic segment splitting | Verified | `dynamicSplit` test; coverage validated |
| HTTP | Adaptive connections | Implemented | Coordinator heuristic; covered by benchmarks, no dedicated test |
| HTTP | Pause / resume | Verified | `pauseResume` test checks the resume offsets |
| HTTP | Retry with backoff, Retry-After, 503 | Verified | `interrupted`, `serviceUnavailable` tests |
| HTTP | Restart recovery | Verified | `restartRecovery` test: new engine instance, no re-download |
| HTTP | Resource change detection | Verified | `resourceChanged` test |
| HTTP | SHA-256 verification | Verified | `checksum` test |
| HTTP | Speed limits (per download, global, schedule override) | Verified | `rateLimit`, `globalOverride`, scheduler tests |
| HTTP | Duplicate detection, safe file names, conflict policy | Verified | `duplicates` test; `NexusCoreTests` sanitization |
| HTTP | Quarantine attribute on completed files | Verified | `singleConnection` test checks `com.apple.quarantine` |
| HTTP | Cookies, credentials (Keychain), proxy | Tested | `NexusNetworkingTests` (Keychain round trip, header building) |
| FTP | Passive mode, REST resume | Tested | FTP client against an in-test FTP server |
| BitTorrent | libtorrent session, v1/v2/hybrid parsing | Verified | `NexusTorrentTests` (`TorrentParser`) |
| BitTorrent | Local swarm download, multi-file, piece verification | Verified | Loopback swarm tests, SHA-256 compared |
| BitTorrent | Magnet metadata retrieval and file selection | Verified | Magnet test via a peer |
| BitTorrent | Tracker announce (HTTP) | Verified | `LocalTracker` test |
| BitTorrent | Private torrent rules | Verified | Private torrent test |
| BitTorrent | Seeding, ratio limit | Verified | Seeding policy test |
| BitTorrent | Rate limits | Verified | Per-torrent limit test |
| BitTorrent | Pause/resume, restart recovery with resume data | Verified | Restart test |
| BitTorrent | DHT, PEX, LSD, UDP trackers, UPnP | Implemented | Wired to libtorrent settings; deliberately not exercised against the public internet in tests |
| Queues | Multiple queues, concurrency caps, priority, reordering | Verified | `QueueSelectorTests`, `concurrencyCap`, `stopStartQueue` |
| Scheduler | Windows, one-shot, bandwidth, confirmed post-completion action | Tested | `SchedulerTests` with an injected clock and power controller |
| Storage | SQLite (WAL), migrations, FKs, indexes, backup and restore | Verified | `NexusPersistenceTests`; smoke test opens and migrates the real file |
| Storage | Settings persistence | Verified | Persistence tests; smoke test reads the theme back from SQLite |
| Browser | Native messaging host ⇄ app IPC | Verified | `NativeHostEndToEndTests` spawn the real host binary |
| Browser | Capture policy, message validation | Tested | `CapturePolicyTests`, `MessageValidationTests`; Node `policy.test.mjs` |
| Browser | Auto-integration with all detected browsers | Tested | `AutoIntegrationTests` (fake launcher, temp home) |
| Browser | One-click Set Up | Tested | `AutoIntegrationTests`; opening a real browser is not automated |
| Browser | IDM-style download and media pop-ups | Tested | `DownloadPromptTests`, `BrowserRequestRoutingTests` |
| Browser | In-page video/audio download button | Tested | Node overlay tests; not yet run inside a live browser by automation |
| Browser | Chrome / Firefox / Safari extensions load in the browser | Implemented | Manifests validated by `build-extensions.sh --check`; manual loading required (Firefox isn't installed on the build Mac) |
| Media | HLS/DASH parsing, DRM refusal, segmented download | Tested | `NexusMediaTests` with fake fetchers |
| Media | AVFoundation muxing | Tested | `MediaMuxerTests` (generated media) |
| Files | ZIP extraction with traversal/bomb protection | Tested | `NexusFileSystemTests` |
| UI | All screens render in light and dark | Tested | `RenderTests` |
| UI | Interactive UI automation (XCUITest) | Not started | Requires Xcode (not available) |
| Release | Release build, bundle verification, DMG, checksums | Verified | `scripts/build-release.sh` + `scripts/verify-release.sh` |
| Release | Developer ID signing, notarization | Implemented | Script paths exist; not executed (no certificate or notary credentials) |
| Release | Universal binary | Not started | Not possible without Xcode (see ROADMAP) |
| Updates | Sparkle (optional) | Implemented | Inert without a feed URL; not exercised |

Known gaps are listed in [docs/ROADMAP.md](docs/ROADMAP.md).
