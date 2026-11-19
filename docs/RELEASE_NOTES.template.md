# Nexus Download Manager __VERSION__

Released __DATE__ · Apple silicon (arm64) · macOS 14 Sonoma or later

## Highlights

- **Accelerated HTTP/HTTPS downloads**: up to 32 parallel connections per file (8 by default) using HTTP Range requests, dynamic segment splitting, adaptive connection counts, pause/resume, automatic retries with backoff, and recovery after a restart.
- **Built-in BitTorrent client** (libtorrent-rasterbar 2.0): magnet links and .torrent files, BitTorrent v1/v2/hybrid, DHT, peer exchange, local peer discovery, HTTP/HTTPS/UDP trackers, file selection, sequential mode, per-torrent and global speed limits, seeding limits by ratio or time, private-torrent rules, and piece verification.
- **FTP downloads** with resume.
- **Media detection** for direct audio/video files, HLS and DASH streams found by the browser extension. DRM-protected and encrypted streams are refused.
- **Browser integration** for Chrome, Firefox and Safari, with user-controlled download capture, excluded domains and file types, and fallback to the browser's own download when Nexus declines.
- **Queues and scheduler**: multiple queues, concurrency limits, priorities, start/stop times, bandwidth schedules, and optional post-completion actions with confirmation.
- **Local-only storage**: SQLite (WAL) with migrations, backup and restore. Passwords and cookies go to the macOS Keychain.
- **Native SwiftUI interface** with Light, Dark and System appearance, a menu bar extra, keyboard shortcuts, and VoiceOver labels.

## Distribution status

- Code signing: `__SIGNING__` (“-” means ad-hoc signature)
- Notarized by Apple: __NOTARIZED__

If the build isn't notarized, see INSTALLATION.md for the one-time “Open” step.

## Known limitations

See `docs/ROADMAP.md` in the source tree for the full list. In summary:

- Universal (Intel) builds aren't produced. The toolchain used (Command Line Tools without Xcode) can't build multi-architecture SwiftPM products, and Apple silicon is the target platform.
- Downloads run while the app is running (including with its window closed, from the menu bar). Quitting the app pauses transfers, which resume on next launch.
- The Safari extension can't take over Safari's own downloads, because Safari offers no download-interception API. Use the context menu or toolbar button instead.
- FTP uses one connection per file.
