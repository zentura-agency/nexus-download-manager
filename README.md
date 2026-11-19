# Nexus Download Manager

A native macOS download manager for Apple silicon. It combines IDM-style multi-connection HTTP acceleration, a full BitTorrent client, browser integration, media stream downloads and scheduled queues in one SwiftUI app. Everything stays on your Mac: there's no account, no cloud service and no remote database.

- **Platform:** macOS 14 Sonoma or later, Apple silicon (arm64)
- **Stack:** Swift 6, SwiftUI, SQLite (GRDB), libtorrent-rasterbar 2.0, Sparkle 2 (optional, off by default)

## Features

| Area | What it does |
|---|---|
| HTTP/HTTPS | Up to 32 connections per file (default 8). HTTP Range with `If-Range` validation and dynamic segment splitting. Adaptive connection count, pause/resume, retries with backoff and `Retry-After`, restart recovery, SHA-256 verification, duplicate detection, safe file names. |
| FTP | Passive mode with `REST` resume, one connection per file. |
| BitTorrent | Magnet links and .torrent files. v1, v2 and hybrid torrents. DHT, PEX, LSD, HTTP/HTTPS/UDP trackers. File selection, sequential mode, priorities, global and per-torrent rate limits, seeding by ratio or time, private-torrent rules, piece verification, fast-resume. |
| Browser | Extensions for Chrome, Edge, Brave, Arc, Vivaldi, Opera, Chromium, Firefox and Safari. Nexus connects to every installed browser automatically and offers one-click setup. IDM-style "Download File Info" pop-up for captured downloads. User-controlled capture with domain, extension and size filters, context menus, "download all links", optional cookie forwarding, and fallback to the browser's own download. |
| Media pop-up | A "Download this video" / "Download this audio" button appears over players on web pages (and docks to the corner for audio without a visible player). It lists the streams found and opens a quality picker in Nexus. |
| Media | Detects direct audio/video, HLS and DASH. Downloads segmented streams and muxes DASH audio and video with AVFoundation. DRM-protected and encrypted media is always refused. |
| Queues | Multiple queues, concurrency limits, priorities, reordering, start/stop schedules, bandwidth schedules, and post-completion quit/sleep/shutdown with confirmation. |
| Files | Automatic categories, conflict policy (rename by default), move, rename, ZIP extraction with traversal and zip-bomb protection, reveal in Finder. |
| Storage | SQLite in WAL mode with migrations, backup and restore. Credentials and cookies go to the macOS Keychain. |
| UI | Sidebar, dashboard with live network chart, sortable and searchable tables, torrent detail tabs (General, Files, Peers, Trackers, Pieces, Activity), menu bar extra, Light/Dark/System themes, keyboard shortcuts, VoiceOver labels. |

## Install

Download `NexusDownloadManager.dmg`, open it, and drag **NexusDownloadManager** to **Applications**. See [docs/INSTALLATION.md](docs/INSTALLATION.md), including the one-time "Open" step for builds that aren't notarized.

## Build from source

```bash
brew install cmake ninja boost      # once, for the static libtorrent/OpenSSL build
scripts/build-vendor.sh             # once, ~2–5 min
swift build && swift test           # develop
scripts/build-release.sh            # tests + signed bundle + DMG in dist/release/
```

Xcode isn't required; the Command Line Tools are enough. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) and [docs/BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md).

## Documentation

| Document | Contents |
|---|---|
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | Modules, concurrency model, key flows, decision records |
| [DOWNLOAD_ENGINE.md](docs/DOWNLOAD_ENGINE.md) | HTTP/FTP/media engine, segmentation, retries, recovery, scheduler, benchmarks |
| [BITTORRENT_ENGINE.md](docs/BITTORRENT_ENGINE.md) | libtorrent integration, features, persistence, security |
| [DATABASE.md](docs/DATABASE.md) | SQLite schema, migrations, backup and restore |
| [BROWSER_INTEGRATION.md](docs/BROWSER_INTEGRATION.md) | Extensions, native messaging, setup per browser |
| [SECURITY.md](docs/SECURITY.md) | Threat model, controls, network connections, signing, licenses |
| [TESTING.md](docs/TESTING.md) | Test suites, local test servers, smoke test, benchmarks |
| [DEVELOPMENT.md](docs/DEVELOPMENT.md) | Setup, layout, conventions |
| [BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md) | Release pipeline, signing, notarization, Sparkle |
| [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) | Feature-by-feature status |
| [ROADMAP.md](docs/ROADMAP.md) | Known limitations and next steps |
| [CHANGELOG.md](CHANGELOG.md) | Release history |

## Privacy

Nexus connects to the network only for its download features: the files you download, BitTorrent peers and trackers, the BitTorrent DHT (on by default, so the torrent engine contacts public DHT routers at launch; turn it off in Settings → BitTorrent), and update checks if you turn them on (off by default). It has no telemetry and uploads nothing about your downloads or browsing. Downloaded files get the standard macOS quarantine flag, so Gatekeeper checks downloaded apps before they first open.

## Licenses of bundled components

GRDB.swift (MIT), Sparkle (MIT), libtorrent-rasterbar (BSD-3-Clause), OpenSSL (Apache-2.0), Boost headers (BSL-1.0). See [docs/SECURITY.md](docs/SECURITY.md).
