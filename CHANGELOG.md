# Changelog

All notable changes are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow semantic versioning.

## [Unreleased]

### Fixed (Build 86 review and GUI QA)
- **⌘N:**
  - A video address typed without `https://` (`youtu.be/…`) now opens the quality picker instead of downloading the page's HTML.
  - A channel, profile or playlist address on a supported site gets a plain message.
  - A single word is no longer accepted as a web address.
- **Site downloads:**
  - Folder, category, queue, priority, speed limit and *Start now* chosen in ⌘N now apply to the site download.
  - Probe and the options that don't apply to a site video are disabled or hidden.
- **Site video tools:**
  - An install that stopped after yt-dlp asks again and installs the rest.
  - Settings offers *Install Missing Components*.
  - Two installs at once (pop-up and Settings) no longer delete each other's files.
  - A failed install shows *Couldn't Install Site Video Support* with *Try Again*.
- **Error messages:**
  - X, Instagram and Facebook errors get plain messages, including "This post has no video to download."
  - yt-dlp's command-line advice is no longer shown.
- **Quality picker:**
  - Letterboxed films are labelled by their resolution class (1920×804 is 1080p), so "Up to 1080p" no longer picks YouTube's 1440p VP9 stream.
  - The original-language, non-DRC audio track is used.
  - Silent clips offer no audio rows.
  - The MP3 size is estimated from the MP3's own bitrate.
  - Dailymotion 60 fps qualities download.
  - The heading shows the video's title.
- **Speed and concurrency:**
  - Site videos share the global or scheduled speed limit as designed.
  - A changed limit applies to a running site video.
  - At most 2 site videos run at once.
- **Progress and Details:**
  - Resuming a two-track site download no longer jumps back in progress.
  - The Details panel explains why site videos have no segments.
- **Browser extension:**
  - Requests from private windows never carry cookies.
  - The video button follows in-page navigation and sends the page's own video.
  - Pages the app refuses (X Likes or Quotes, Instagram audio pages) get no button.
  - A missing native host is reported as such.
  - Video page rules are shared with the app through one test table.
- **Install script:** `scripts/install-latest.sh` installs every build safely and leaves exactly one Nexus app (see docs/BUILD_AND_RELEASE.md).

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
