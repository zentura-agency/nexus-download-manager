# Testing

All Swift tests use **Swift Testing** (`import Testing`, `@Suite`, `@Test`). None use XCTest. Tests run only against loopback servers, temporary directories and in-memory or temporary databases. They never use the public network, the real data folder (`~/Library/Application Support/NexusDownloadManager`) or real browser profiles.

```bash
swift test                                   # every Swift suite
swift test --filter NexusDownloadEngineTests # one target
swift test --filter "HTTP transfers"         # one suite by name
node --test BrowserExtensions/tests/         # extension policy/protocol tests (Node 20+)
```

## Test targets

Counts are `@Test` functions. A parameterized test (`arguments:`) counts once here but runs one case per argument.

| Target | Tests | Suites | What it covers |
|---|---:|---|---|
| `NexusCoreTests` | 57 | Download state machine · Segment planning · HTTP Content-Range validation · Filename sanitization · Content-Disposition parsing · Path safety · URL validation · Retry policy · Progress and speed · Rate limiter · Event broadcaster · Settings · Classification and formatting | Allowed and invalid transitions and restart recovery mapping. Segment tiling, minimum segment size and split candidates. `Content-Range` parsing. Sanitizing names (separators, bidi characters, 255 bytes, unique names). Traversal and symlink-escape rejection. URL and redirect validation and redaction. Backoff, jitter and Retry-After. Token-bucket accuracy and cancellation. Settings defaults, clamping and tolerant decoding. `NEXUS_DATA_DIR`. |
| `NexusPersistenceTests` | 55 | Schema and migrations · GRDBDownloadRepository · GRDBTorrentRepository · GRDBSettingsRepository · Categories, queues, schedules, history, browser integrations · DatabaseMaintenanceService · Performance smoke tests | Fresh file database (WAL, foreign keys, `synchronous = NORMAL`). All tables, indexes and seed data. `CHECK` constraints and cascades. Refusing newer or non-database files. Repository round trips, atomic `saveProgress`, sensitive headers never stored. Backup → modify → restore, rejection of invalid candidates, integrity check and vacuum. 1000 inserts and a 1000-update progress batch each under 2 s. |
| `NexusNetworkingTests` | 52 | HTTP response validation · Redirect policy · HTTP header building · HTTP streaming · Probe against LocalHTTPServer · FTP client · Proxy configuration · Network reachability · Secret storage | 206/200/416 handling, `Content-Range` and validator mismatches, weak ETags. Redirects: credential stripping across hosts, downgrade blocking, loops. Header injection. Backpressure with 64 MiB at loopback speed. Cancellation. Probe strategy (HEAD, `0-0` GET, 405 fallback, ignored ranges). FTP over a fake server (EPSV/PASV, REST, SIZE, login errors, backpressure). Keychain and in-memory secret stores. |
| `NexusFileSystemTests` | 24 | Sparse file writer · File placement · Download locations and temporary files · Hashing and integrity · ZIP extraction | Concurrent `pwrite`s, resume, symlink refusal. Atomic finalize and the three conflict policies. Directory resolution, free-space checks, orphan cleanup. SHA-256 vectors and cancellation. ZIP: stored, deflate and ZIP64; traversal, symlinks, bombs, encryption, CRC errors, truncated archives. |
| `NexusDownloadEngineTests` | 24 functions / 27 cases | Queue selection · Queue processing · Download scheduler · HTTP transfers over loopback | Queue ordering and limits. Global speed-limit override. Scheduler windows, bandwidth limits and post-completion confirmation (with a manual clock). Single and 8-connection transfers (the single-connection test also checks the `com.apple.quarantine` attribute on the finished file), falling back when a server ignores `Range`, resuming after dropped connections, pause/resume and engine restart, a server-side change between pause and resume never producing a corrupt file, invalid URLs (4 parameterized cases), 404 without retries, 503 retried, expected SHA-256, duplicates, per-download speed limit, dynamic splitting. |
| `NexusTorrentTests` | 26 | TorrentParser · MagnetLinkParser · Local swarm (loopback) · Magnet metadata retrieval · Pause, resume and restart recovery · Seeding policy and rate limits · Tracker announces | See [BITTORRENT_ENGINE.md](BITTORRENT_ENGINE.md#tests). Real libtorrent sessions on `127.0.0.1` with a local HTTP tracker. |
| `NexusMediaTests` | 63 | HLS attribute lists · HLS parser · DASH parser · ISO 8601 durations · DASH template identifiers · Media classification · Media inspection · Media download request builder · HLS download handler · DASH download handler · Media muxer (real AVFoundation media) | Parsers (master and media playlists, BYTERANGE, EXT-X-MAP, SegmentTemplate, SegmentTimeline, SegmentList, SegmentBase). Encryption, DRM and live refusal. Segment caps. Handlers with a fake fetcher (concurrency, resume, retries, cancellation, mux-failure fallback). A real AVFoundation mux of H.264 and AAC files generated with `AVAssetWriter`. |
| `NexusBrowserBridgeTests` | 71 | Native messaging framing · Browser message decoding and validation · Capture policy · nexusdm:// URL scheme codec · IPC server and client over a Unix socket · Browser integration manager · Native host manifest installer · nexus-native-host end to end · Browser catalog and auto-integration · Browser request routing | Framing and size limits. Field validation and header allow-list. Every capture rule. Cookies never travel in URLs. Socket `0600`/`0700`, peer uid rejection, connection bounds, slow and oversized requests. Manifests in a temporary home directory, Chrome ID derived from the manifest key. The full host → IPC → manager chain. Catalog bundle ids, discovery of unlisted Chromium browsers by profile layout (Electron apps excluded), auto-integration (installed browsers only, the setting, a missing host executable), Set Up with a fake launcher, and the pop-up routing rules (streams, overlay picks, URL-scheme confirmation, headless). |
| `NexusUITests` | 83 | IDM-style download pop-ups · Design system · Theme manager · Settings persistence · Download/torrent filtering, search and sorting · Sidebar counts · Pure UI helpers · Coordinator and notifications · NexusUI stateful (AppModel reacts to service events · Actions call the right engine methods · Sheet and screen view models · Rendering in light and dark appearance) | View models and `AppModel` against fake engines and repositories (`Tests/NexusUITests/Support`): event handling and progress coalescing, every user action reaching the right engine method, errors shown as banners, settings writes serialized. Download pop-ups as floating panels that close cleanly, and browser headers and cookies carried from the prefilled form into the engine request. WCAG AA contrast of status colors. Offscreen rendering (next section). |

Total: 455 `@Test` functions.

## Local test infrastructure

`Sources/NexusTestSupport` is a library target used by the networking, download engine, torrent and media tests and by `nexus-bench`. Everything binds to `127.0.0.1` on ephemeral ports.

- **`LocalHTTPServer`** (`LocalHTTPServer.swift`, `+Responder.swift`). A deterministic HTTP/1.1 server with keep-alive and many concurrent connections. Each registered path takes `ResourceOptions` that simulate real servers:
  - range support, or a misbehaving server that ignores `Range` while still advertising `Accept-Ranges`
  - strong or weak ETag and Last-Modified with correct `If-Range` behavior
  - a per-connection throughput cap (`bytesPerSecond`)
  - mid-body connection drops (`failAfterBytes`, `failureCount`)
  - scripted status sequences with `Retry-After`
  - `HEAD` answered with 405, redirects, required headers, extra headers and server-side content changes

  Every request is recorded per path, so tests can assert on what was sent.
- **`LocalTracker`**. A minimal HTTP BitTorrent tracker: `/announce` with compact peers (never including the requester) and `/scrape`, bencoded responses, configurable interval.
- **`AsyncNWConnection`**, `HTTPRequestHead`: helpers for the servers.
- **`TestPaths`**. Short `/tmp/nx-xxxxxxxx` directories (Unix socket paths must stay under 104 bytes) with symlinks resolved.
- Per-target fakes: `FakeFTPServer` (networking), `FakeHTTPFetcher` and `TestMediaFactory` (media), `TestSwarm` (torrent), in-memory repositories (engine, torrent, UI), and `EngineHarness` (download engine).

Isolation:

- Databases are `DatabaseManager.inMemory()` or files in temporary directories.
- Secrets use `InMemorySecretStore`. The single Keychain test uses a unique service prefix (`com.nexusdm.tests.<uuid>`), removes its items, and is reported as a known issue if the environment denies Keychain access.
- Torrent sessions use `TorrentSessionOverrides.loopback()`: DHT, LSD, UPnP and NAT-PMP off.
- Manifest installer tests use a temporary home directory.

## How the UI is tested without XCUITest

The project builds with SwiftPM and the Command Line Tools only (ARCHITECTURE ADR-1). XCUITest, which needs Xcode and a UI-testing bundle, isn't available. The UI is tested in three layers instead:

1. **View models and `AppModel`** run against fake engines and repositories. Tests drive user actions and service events and assert on the resulting state and engine calls. This is where most UI behavior is covered.
2. **Pure helpers**: filtering, sorting, file trees, piece-map bucketing, segment layout, peer masking, validation.
3. **Offscreen rendering** (`Tests/NexusUITests/RenderTests.swift`, `Support/Rendering.swift`):
   - The real SwiftUI views are placed in an `NSHostingView` inside a borderless offscreen `NSWindow`, at 1100 × 720 by default, with an explicit `NSAppearance` (`.aqua` or `.darkAqua`).
   - After a 150 ms settle time for `.task`/`onAppear` work, the view is captured with `bitmapImageRepForCachingDisplay` and `cacheDisplay`.
   - The bitmap is sampled every 6 px for mean luminance, the number of distinct colors and a coarse fingerprint.
   - Tests render in both appearances and check that each render has content, that dark mode is clearly darker (semantic colors adapt), and that navigating changes the content.
   - Rendered: the main window for each sidebar selection, the dashboard, the downloads table and inspector, every torrent detail tab and settings tab (parameterized), sheets, and empty and loading states.

These are **not** pixel snapshot tests. No reference images are stored, so small visual regressions aren't caught.

Limitations: there's no automation of real clicks, keyboard focus, menus, drag and drop, window management or VoiceOver. Those, and features that need a real app bundle (notifications, URL scheme, document types, the Safari extension, launch at login), have to be checked by hand on a built app (`scripts/build-app.sh && open dist/build/NexusDownloadManager.app`).

## Browser extension tests

```bash
node --test BrowserExtensions/tests/
```

`BrowserExtensions/tests/package.json` points Node at `index.mjs`, which imports every `*.test.mjs`. There are 24 tests:

- `policy.test.mjs` (18): config normalization, eligibility (user toggle, incognito, `finalUrl`), domain and extension filters, size threshold, host matching, extension parsing, batch link filtering, media classification, origin patterns, and the in-page overlay helpers: video eligibility, button placement, item ordering, labels and sizes, and the smaller audio thresholds with the button placed above audio players.
- `protocol.test.mjs` (6): envelope fields and request ids, header allow-list, cookie size limit, batch and media builders, response recognition, and the manifests' extension identities.

They test the pure `policy.js` and `protocol.js` modules without a browser. Background-script behavior that needs browser APIs (download takeover, context menus, permissions) isn't covered by automated tests. The app side of the same rules is covered by `NexusBrowserBridgeTests`.

`BrowserExtensions/build-extensions.sh --check` additionally runs `node --check` on every assembled script and verifies that every file a manifest references exists.

## Launch smoke test

```bash
NEXUS_DATA_DIR="$(mktemp -d)" dist/build/NexusDownloadManager.app/Contents/MacOS/NexusDownloadManager --smoke-test
```

`Sources/NexusDownloadManager/SmokeTest.swift` builds the real composition root headlessly. It uses an in-memory secret store, and a torrent session on `127.0.0.1:0` with DHT, LSD, UPnP and NAT-PMP off.

The smoke test runs with browser auto-integration turned off (`DependencyContainer.Options.autoIntegrateBrowsers = false`) and an in-memory secret store, so it never writes native-host manifests into real browser profiles or touches the Keychain.

Each check prints `[smoke] ok` or `FAIL`:

1. services started without problems
2. the SQLite file exists
3. migrations applied
4. `integrity_check` = `ok`
5. default queue present
6. at least 6 categories seeded
7. a settings change (theme = dark) reads back through a fresh repository
8. the libtorrent session is listening
9. the browser IPC socket is listening
10. the download engine is idle
11. the default download directory resolves

It then shuts down and prints `SMOKE-TEST-PASSED` (exit 0) or `SMOKE-TEST-FAILED` (exit 1). `scripts/build-release.sh` runs it against the built bundle with a temporary `NEXUS_DATA_DIR`.

Without `NEXUS_DATA_DIR`, the smoke test uses a throwaway `/tmp/nexus-smoke-<id>` folder and deletes it afterwards, so it never touches your real data. With `NEXUS_DATA_DIR` set, it uses that folder and leaves it in place.

## Benchmarks

`nexus-bench` measures HTTP throughput and database write speed with the real engine on loopback:

```bash
swift run -c release nexus-bench
swift run -c release nexus-bench --size 32 --connections 1,4,8 --throttle 4096
swift run -c release nexus-bench --mode db --rows 10000
```

Options, methodology and the reference results are in [DOWNLOAD_ENGINE.md](DOWNLOAD_ENGINE.md#benchmarks). Benchmarks aren't part of `swift test`. The only timing assertions in the test suite are the generous persistence smoke checks (each under 2 s) and the rate-limit tests.

## Known toolchain issue: `TestingMacros` plugin

With SwiftPM's `swiftbuild` build backend, a build of the test targets sometimes fails with:

```
plugin for module 'TestingMacros' not found
```

This is an intermittent toolchain problem, not a code error. Re-running usually succeeds.

- `scripts/lib/swift-retry.sh` defines `swift_retry`. It runs a command up to **4 times**, but only retries when the output contains exactly that message. Any other failure is returned at once with its output and exit code.
- `scripts/build-release.sh` uses it for `swift build --build-tests`, then runs `swift test --skip-build` without retries, so real test failures are never hidden.
- Locally, either re-run the build or, as [DEVELOPMENT.md](DEVELOPMENT.md) describes for incremental builds, delete `.build/arm64-apple-macosx/debug/<Target>Tests.build` and rebuild.

