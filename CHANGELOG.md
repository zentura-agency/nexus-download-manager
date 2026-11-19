# Changelog

All notable changes are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow semantic versioning.

## [1.0.0] — 2026-11-19

First release.

### Added
- Multi-connection HTTP/HTTPS engine: Range/`If-Range` validation, dynamic segment splitting, adaptive connections, global connection budget, retries with backoff and `Retry-After`, network-aware waiting, global and per-download speed limits, crash and restart recovery, SHA-256 verification.
- FTP downloads (passive mode, `REST` resume).
- BitTorrent client on libtorrent-rasterbar 2.0.15: magnet links and .torrent files, v1/v2/hybrid, DHT, PEX, LSD, trackers, file selection, sequential mode, limits, seeding policies, private torrents, fast-resume persistence.
- HLS and DASH media downloads with DRM and encryption refusal and AVFoundation muxing.
- Browser integration for Chrome, Firefox and Safari: native messaging host, Unix-socket IPC, capture policy, `nexusdm://` URL scheme.
- Queues, priorities, reordering, time and bandwidth schedules, confirmed post-completion actions.
- SQLite persistence (GRDB, WAL, migrations, backup and restore). Keychain storage for secrets.
- SwiftUI interface with Light/Dark/System themes, menu bar extra, dashboard, statistics and settings.
- Release tooling: vendor build, app bundle assembly, DMG creation, signing and notarization hooks, verification script, launch smoke test, benchmarks.
- Automatic browser integration: detects Chrome (all channels), Edge, Brave, Arc, Vivaldi, Opera, Opera GX, Chromium, Firefox editions, LibreWolf and Safari; registers the native host at launch; one-click Set Up per browser.
- IDM-style pop-ups: "Download File Info" for captured downloads, and a media quality picker.
- In-page "Download this video / audio" button with a panel of detected streams and files.
- Completed downloads carry the macOS quarantine attribute.
- Schedule bandwidth limits also apply to torrents.

### Fixed during release hardening
- Ad-hoc-signed builds crashed at launch because Hardened Runtime library validation rejected the embedded Sparkle framework. Ad-hoc builds now add `disable-library-validation`; Developer ID builds don't.
- Dynamically split download segments could reuse an existing segment index and stall the download.
- A schedule without a stop time never closed its window, so it didn't fire again the next day.
- Rate limiter delivered less bandwidth than configured; negative `Content-Range` starts were accepted; "no seeding limit" didn't survive a settings round trip; host names containing spaces were accepted.
