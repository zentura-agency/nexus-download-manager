# Changelog

All notable changes are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow semantic versioning.

## [Unreleased]

## [1.0.0] — 2026-11-29

First public release. Version 1.0.0 was first built internally on 2026-11-19. This release adds the features and fixes below to that build.

### Added since the internal build
- **Playlists and channels:**
  - Paste a YouTube playlist or channel address (`@name`, `/channel/…`), a Dailymotion playlist, or a watch link that names a playlist.
  - Choose the items, video or audio, and a quality. Each item becomes its own numbered download, in a folder named after the playlist.
  - Up to 1,000 items are listed. Mixes, private items and deleted items are skipped.
- **Several files from a folder page:** Batch Download (⌘B) finds the file links on Apache, nginx and h5ai listings and download pages. It shows a checklist, file-type switches and an optional subfolder named after the page.
- **Videos from any site:**
  - Pages on other sites go to the yt-dlp engine, never with cookies.
  - ⌘N offers *Find Videos on This Page*. Pages with several videos open the playlist chooser.
  - LinkedIn joins the named sites.
- **Download safety** (Settings → Privacy → Download Safety):
  - A warning before a program or installer from a new site, plain http, a bare IP address, a look-alike domain or a disguised name.
  - A note for archives and macro documents. *Trust this site* turns warnings off for one site.
  - After download, a Gatekeeper assessment and an optional ClamAV scan, shown in the Details panel.
- **Updates:**
  - Sparkle checks the newest GitHub release about once a day (on by default) and shows the release notes before installing.
  - Updates are verified with the project's Ed25519 key. `scripts/make-appcast.sh` signs a release and writes its feed.
- **Browser extension:**
  - A redesigned in-page button and panel. The button is a light card that reads on dark, bright and busy video, with a separate, full-size ×; on small players it shrinks to an icon. Page styles can no longer squeeze it or push the label into the divider. Right-to-left titles read correctly, and high-contrast mode keeps a visible edge.
  - The panel is titled with the video's name (or "Download with Nexus"), lines up every row behind an icon, and shows each file's size once.
  - No duplicate quality rows for the same stream.
  - A "Download this video" button for players on any site, and "Download this playlist" in the popup.
- **Publishing:** MIT license, a user guide README, a contribution guide, a code of conduct, a security policy, pull request and issue templates, code owners and CI.

### Fixed since the internal build
- **⌘N:**
  - A video address typed without `https://` (`youtu.be/…`) now opens the quality picker instead of downloading the page's HTML.
  - A channel, profile or playlist address on a supported site gets a plain message.
  - A single word is no longer accepted as a web address.
  - A playlist or channel address gets the same form as a video page: *Probe* is disabled, each video is named after itself, and *Connections*, the checksum and the user name and password are hidden.
  - A link to a file (`Setup.dmg`, `tool.zip`) no longer offers *Find Videos on This Page*. Pages whose name has a dot (`article.v2`) still offer it, and so do stream playlists (`.m3u8`, `.mpd`), whose video only the site engine can download (*Download* saves just the playlist's text).
  - An address Nexus can't use gets a plain message, such as "That doesn't look like a web address", instead of "Invalid URL: invalid host". A host and port, or a user name and password, typed without `https://` (`nas:5000/…`, `admin:secret@nas/…`) and invisible characters copied along with an address each get their own advice. Several addresses on separate lines are pointed to Batch Download (⌘B).
  - A page on a supported site that isn't a video says what can be opened there (YouTube: video, playlist or channel; Dailymotion: video or playlist; Facebook: video or reel; Instagram, X and LinkedIn: video or post).
- **Site downloads:**
  - Folder, category, queue, priority, speed limit and *Start now* chosen in ⌘N now apply to the site download.
  - Probe and the options that don't apply to a site video are disabled or hidden.
- **Accessibility:** Nexus no longer freezes when VoiceOver, or another app that reads the screen (a password manager, a window manager), looks at a sheet that has just shown a message such as "Couldn't Read This Video". The message view caused an endless layout loop in SwiftUI.
- **Pages with several videos:** each video you pick downloads that video. A video that shares the page's address is fetched from the page by its position when its download starts, so the chosen quality applies and a download that waits in the queue or resumes later still works. Each one is its own download, so the second is no longer skipped as a duplicate of the first. A page whose only video has no address of its own opens the chooser instead of saying Nexus can't find a video.
- **Site video tools:**
  - The engine's output is read in full, up to its last line, even on a busy Mac. Before, a quick engine run could lose its output after 5 seconds, so reading a video could fail or a finished download could be reported as not saved. A helper program still running when the engine exits can delay a download or reading a video by 10 seconds at most, and Pause and Cancel still work right away.
  - The first-use notice names LinkedIn and other sites and says the tools keep themselves up to date.
  - An install that stopped after yt-dlp asks again and installs the rest.
  - Settings offers *Install Missing Components*.
  - Two installs at once (pop-up and Settings) no longer delete each other's files.
  - A failed install shows *Couldn't Install Site Video Support* with *Try Again*.
  - The install notice now says the tools are also used for LinkedIn and many other sites.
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

### Included in the internal build of 2026-11-19

#### Added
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

#### Fixed during release hardening
- Ad-hoc-signed builds crashed at launch because Hardened Runtime library validation rejected the embedded Sparkle framework. Ad-hoc builds now add `disable-library-validation`; Developer ID builds don't.
- Dynamically split download segments could reuse an existing segment index and stall the download.
- A schedule without a stop time never closed its window, so it didn't fire again the next day.
- Rate limiter delivered less bandwidth than configured; negative `Content-Range` starts were accepted; "no seeding limit" didn't survive a settings round trip; host names containing spaces were accepted.
