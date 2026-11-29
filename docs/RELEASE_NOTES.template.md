# Nexus Download Manager __VERSION__

Released __DATE__ · Apple silicon (arm64) · macOS 14 Sonoma or later

## Highlights

- **Fast downloads:** up to 32 connections per file (8 by default). Parts split and rebalance as they finish. Pause, resume, automatic retries, and recovery after a restart. HTTP, HTTPS, FTP, HLS and DASH.
- **Videos and audio from websites:** YouTube, Dailymotion, Facebook, Instagram, X and LinkedIn, plus many other sites through the yt-dlp engine. Choose the quality, or audio only as M4A or MP3. The tools are installed only when you agree, and each one is checked against its published checksum.
- **Playlists and channels:** paste the address of a YouTube playlist or channel, or of a Dailymotion playlist. Choose the videos, and each one downloads into a folder named after the playlist.
- **Several files at once:** paste many links, or a folder page (Apache, nginx or h5ai listings). Then tick the files you want.
- **Download safety:** a warning before a program or installer from a new site, plain http, a bare IP address, a look-alike domain or a disguised file name. After download, Gatekeeper checks it (and ClamAV, if installed).
- **BitTorrent** (libtorrent 2.0): magnet links and .torrent files, v1, v2 and hybrid, DHT, peer exchange, file selection, sequential download, and seeding limits.
- **Browser extensions** for Chrome, Brave, Edge and other Chromium browsers, Firefox and Safari:
  - take over downloads (optional, with filters);
  - a "Download this video" button on web pages;
  - "Download this playlist" and "Download links on this page".
  - Cookies are sent only if you allow it, and never from private windows.
- **Updates:** Nexus checks for new versions about once a day and shows the release notes before installing. Every update is signed.
- **Local only:** no account, no cloud and no telemetry. Data is kept in SQLite on your Mac, and passwords and cookies in the Keychain.

## Distribution status

- Code signing: `__SIGNING__` ("-" means an ad-hoc signature)
- Notarized by Apple: __NOTARIZED__

If the build isn't notarized, macOS asks you to allow the first launch once. See INSTALLATION.md (macOS 15 and later: System Settings → Privacy & Security → Open Anyway).

## Known limitations

- **Platform:** Apple silicon only. No Intel builds.
- **Extensions:** they aren't in the Chrome Web Store or on addons.mozilla.org.
  - Chromium browsers load them unpacked.
  - Firefox loads a temporary add-on, which must be loaded again after Firefox restarts.
  - Safari needs "Allow Unsigned Extensions" each time it starts.
- **Site videos:**
  - They depend on yt-dlp and can fail when a site changes, until yt-dlp updates.
  - DRM-protected video, live streams and private or members-only content aren't downloaded.
- **Playlists:** at most 1,000 items are listed. YouTube mixes aren't offered.
- **Folder pages:** pages that build their file list with JavaScript can't be read from their address. Use the extension's "Download links on this page".
- **Safety:** Nexus isn't an antivirus. Only apps, installers and disk images get the Gatekeeper check, and ClamAV scanning needs ClamAV installed.
- **Running:** downloads run while the app runs, including with its window closed. Quitting pauses them until the next launch.
- **Safari:** Safari can't hand its own downloads to Nexus. Use the context menu or the toolbar button instead.
- **FTP:** one connection per file.
