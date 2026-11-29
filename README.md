# Nexus Download Manager

[![CI](https://github.com/zentura-agency/nexus-download-manager/actions/workflows/ci.yml/badge.svg)](https://github.com/zentura-agency/nexus-download-manager/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/zentura-agency/nexus-download-manager?sort=semver)](https://github.com/zentura-agency/nexus-download-manager/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A fast, native download manager for Macs with Apple silicon, in the spirit of IDM. It speeds up downloads with multiple connections and includes a full BitTorrent client. It also downloads videos and audio from YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn and many other sites, including whole playlists. Browser extensions for Chrome, Brave, Edge, Firefox and Safari hand downloads over to it.

Everything stays on your Mac. There is no account, no cloud service and no telemetry.

---

## Contents

- [Requirements](#requirements)
- [Download](#download)
- [Install](#install)
- [First launch](#first-launch)
- [What Nexus can do](#what-nexus-can-do)
- [Browser extensions](#browser-extensions)
- [Videos, audio and playlists from websites](#videos-audio-and-playlists-from-websites)
- [Several files at once and folder pages](#several-files-at-once-and-folder-pages)
- [Download safety](#download-safety)
- [Updates](#updates)
- [Privacy and network connections](#privacy-and-network-connections)
- [Limitations](#limitations)
- [How 1.0.0 was tested](#how-100-was-tested)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [Build from source](#build-from-source)
- [Contributing](#contributing)
- [License and third-party components](#license-and-third-party-components)

---

## Requirements

| | |
|---|---|
| Mac | Apple silicon (M1 or later). Intel Macs are not supported. |
| macOS | 14 Sonoma or later |
| Disk | About 40 MB for the app. About 130 MB more if you install the optional site-video tools. |
| Browsers (optional) | Chrome, Brave, Edge, Arc, Vivaldi, Opera, Chromium, Firefox (128 or later), Safari |

## Download

Get the latest version from the **[Releases page](https://github.com/zentura-agency/nexus-download-manager/releases/latest)**. The current version is **[1.0.0](https://github.com/zentura-agency/nexus-download-manager/releases/tag/v1.0.0)** (build 122). Direct links to the newest files:

- [NexusDownloadManager.dmg](https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/NexusDownloadManager.dmg)
- [SHA256SUMS.txt](https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/SHA256SUMS.txt)

Each release includes:

| File | Use it for |
|---|---|
| `NexusDownloadManager.dmg` | Installing (recommended) |
| `NexusDownloadManager-ARM64.zip` | The same app as a ZIP, also used by the in-app updater |
| `SHA256SUMS.txt` | Checking that your download is intact |
| `appcast.xml` | The update feed that installed copies read |

To check the download, open Terminal in the folder that holds the files and run:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

Both lines should end in `OK`.

## Install

1. Open `NexusDownloadManager.dmg`.
2. Drag **NexusDownloadManager** onto the **Applications** folder.
3. Eject the disk image: in Finder, select the "Nexus Download Manager" disk and press ⌘E.
4. Open **Applications**, then open **NexusDownloadManager**.

Run Nexus from Applications, not from the disk image or your Downloads folder. Otherwise macOS runs it from a temporary read-only copy, and Nexus can't update itself.

### The first time you open it

Releases are currently **ad-hoc signed and not notarized by Apple**, because the project has no paid Apple Developer ID yet. The first time you open one, macOS Gatekeeper blocks it, and you allow it once.

**macOS 15 Sequoia and later:**

1. Open **NexusDownloadManager**. macOS says it "could not verify" the app. Click **Done** (not Move to Trash).
2. Open **System Settings → Privacy & Security** and scroll down to *Security*.
3. Next to the message about NexusDownloadManager, click **Open Anyway**, then confirm with your password or Touch ID.
4. In the next dialog, click **Open Anyway** again.

The **Open Anyway** button appears for about an hour after macOS blocks the app. If it's gone, open the app again first.

**macOS 14 Sonoma:** Control-click (or right-click) **NexusDownloadManager** in Applications, choose **Open**, then click **Open** in the dialog.

You only need to do this once. Updates installed by the app itself don't ask again.

### Updating an existing installation

When an update is available, Nexus tells you and installs it itself (see [Updates](#updates)). To install a downloaded DMG by hand instead:

1. Quit Nexus (⌘Q).
2. Drag the new app onto Applications and choose **Replace**.

Your downloads, settings and history are kept, because they live in your user Library, not inside the app.

## First launch

- **Data folder:** Nexus creates its data folder at `~/Library/Application Support/NexusDownloadManager/`. It holds a local SQLite database, logs and the optional site-video tools.
- **Where downloads go:** your **Downloads** folder, sorted into category folders (Videos, Music, Documents, Archives, Programs, Others). Change this in **Settings → General**.
- **Permissions:** macOS asks only when a feature needs something:
  - notifications, at your first completed download;
  - automation of System Events, only if you schedule *Sleep* or *Shut down* after downloads finish.
- **Passwords and cookies** you give to Nexus are stored in your login Keychain, never in the database.

## What Nexus can do

| Area | Features |
|---|---|
| Fast downloads | Up to 32 connections per file (8 by default), which split and rebalance as parts finish. Pause and resume. Automatic retries. Recovery after a crash or restart. Speed limits per download and overall. Duplicate detection. SHA-256 check. |
| Protocols | HTTP, HTTPS, FTP (passive, with resume), HLS and DASH streams, BitTorrent |
| BitTorrent | Magnet links and .torrent files (v1, v2, hybrid). DHT, peer exchange, local discovery, trackers. Choose which files to download. Sequential download. Seeding limits by ratio or time. Private-torrent rules. |
| Videos and audio from sites | YouTube, Dailymotion, Facebook, Instagram, X and LinkedIn, plus any site the yt-dlp engine knows (about 1,800) or whose player it can read. Choose the quality, or audio only as M4A or MP3. Whole playlists and channels. See [below](#videos-audio-and-playlists-from-websites). |
| Several files | Paste many links, or the address of a folder page (Apache, nginx, h5ai listings and download pages), then tick the files you want. See [below](#several-files-at-once-and-folder-pages). |
| Browser integration | Takes over browser downloads (optional, with filters). Adds a "Download this video" button on web pages, a context menu item and "Download links on this page". See [Browser extensions](#browser-extensions). |
| Queues and schedules | Several queues with their own limits. Priorities. Start and stop times. Bandwidth schedules. Sleep, shut down or quit after finishing (with confirmation). |
| Safety | A warning before risky downloads, and a Gatekeeper check (plus ClamAV, if you install it) after programs download. See [Download safety](#download-safety). |
| Interface | Dashboard with a live speed chart, searchable lists, a details panel, a menu bar icon, light, dark and system themes, keyboard shortcuts and VoiceOver labels. |

**Keyboard shortcuts:**

| Shortcut | Action |
|---|---|
| ⌘N | New Download |
| ⌘B | Batch Download |
| ⌘O | Open Torrent |
| ⇧⌘M | Add Magnet Link |
| ⌘F | Find |
| ⇧⌘P / ⇧⌘R | Pause All / Resume All |
| ⌘R | Retry the selected downloads |
| ⌘⌫ | Remove the selected downloads from the list |
| ⌘I | Show or hide the Details panel |
| ⌘, | Settings |

## Browser extensions

The extensions send downloads, videos and links from your browser to Nexus. Set them up in Nexus under **Tools → Browser Integration**. Nexus registers its helper ("native host") with every browser it finds, and shows step-by-step instructions there.

| Browser | How to add the extension |
|---|---|
| Chrome, Brave, Edge, Arc, Vivaldi, Opera, Chromium | In Nexus click **Reveal Extension Folder**. In the browser open `chrome://extensions` (Brave: `brave://extensions`), turn on **Developer mode**, click **Load unpacked** and choose the `chrome` folder. |
| Firefox | Open `about:debugging#/runtime/this-firefox`, click **Load Temporary Add-on…** and choose `manifest.json` in the `firefox` folder. Firefox removes temporary add-ons when it quits, so load it again after a restart. |
| Safari | Open **Safari → Settings → Extensions** and turn on **Nexus Download Manager**. For builds that aren't notarized, first turn on **Settings → Advanced → Show features for web developers**, then **Develop → Allow Unsigned Extensions**. Safari resets this when it quits. |

What the extensions do:

- **Take over downloads** (optional): files the browser starts downloading go to Nexus instead. You can filter by file type, site and size. Private and incognito windows are never taken over.
- **"Download this video" on web pages:** a small button over video and audio players. It opens a panel titled with the video's name, listing what Nexus can download.
  - On YouTube, Dailymotion, Facebook, Instagram, X and LinkedIn it sends the video's own page.
  - On other sites whose player streams in small pieces, Nexus's site engine reads the page.
- **Popup:**
  - "Download this video" when the tab shows one video on YouTube, Dailymotion, Facebook, Instagram, X or LinkedIn;
  - "Download this playlist" on YouTube playlist and channel pages and on Dailymotion playlist pages;
  - "Download links on this page", and the list of media found on the tab.
- **Context menu:** "Download with Nexus" on links.
- **Cookies:**
  - Sent only if you click **Allow** in the popup, and only to Nexus.
  - Never from private windows.
  - Safari never sends cookies.

## Videos, audio and playlists from websites

The first time you download from a video site, Nexus asks before installing three free tools from their official releases. They run as separate programs, and Nexus checks each one against its published checksum before using it:

- **yt-dlp**, the site engine (GPLv3+: yt-dlp's own code is Unlicense, but the macOS release that Nexus installs includes GPLv3+ code);
- **Deno**, the JavaScript runtime YouTube needs (MIT);
- **ffmpeg**, which joins video and audio and makes MP3 files (GPL).

They take about 130 MB, update themselves, and you can manage or remove them in **Settings → Site Video**.

**How to download:**

- **One video:** copy the video's address and press ⌘N, or use the browser's "Download this video". In the picker, choose **Video** (best first, labelled 2160p, 1440p, 1080p…) or **Audio only** (M4A or MP3).
- **A playlist or channel:** paste its address, e.g. `youtube.com/playlist?list=…`, `youtube.com/@channel` or `dailymotion.com/playlist/…`.
  - Nexus lists the videos. You choose which ones, video or audio, and a quality.
  - Each video becomes its own download, numbered, in a folder named after the playlist. A watch link that also names a playlist offers "Download the whole playlist instead".
- **Any other site:**
  - In ⌘N, use **Find Videos on This Page**, or the **Download this video** button on the page.
  - Pages with several videos open the same chooser as playlists.

**What Nexus never downloads:**

- DRM-protected video (Netflix-style protection);
- live streams;
- private or members-only videos, unless you choose to use your own browser session for a site where you're signed in. Nexus asks first, and the session stays on your Mac.

Only download what you're allowed to save. Many sites' terms limit downloading.

## Several files at once and folder pages

Press **⌘B** (Batch Download) and paste:

- **Many links**, one per line. A range such as `file[01-20].zip` becomes 20 links.
- **The address of a folder page or download page**, then click **Find Files on This Page**.
  - Nexus lists the file links (Apache, nginx and h5ai folder listings, mirror pages…).
  - Untick what you don't want, or switch whole file types on and off (e.g. keep `MP4`, drop `SRT`).
  - Save them in a folder named after the page.

If a page draws its list with JavaScript, Nexus can't read it from its address. Use **Download links on this page** in the browser extension instead: it reads the page as the browser shows it.

## Download safety

Nexus is **not an antivirus**. It adds checks around downloads, and macOS does the rest.

**Before a download** (Settings → Privacy → Download Safety):
- Nexus asks before downloading a **program or installer** (`.dmg`, `.pkg`, `.app`, `.exe`, scripts…) in any of these cases:
  - from a site you haven't downloaded from before;
  - over unencrypted `http`;
  - from a bare IP address or a look-alike domain name;
  - with a name that hides its real type, such as `invoice.pdf.exe`.
- Archives and Office files with macros from new sites get a note.
- **Trust this site** turns warnings off for one site.
- Programs your browser hands over never start without you seeing the warning.

**After a program, installer, disk image or archive downloads:**
- **Gatekeeper** checks whether it is signed and notarized by Apple. The Details panel shows the result, e.g. "Notarized by Apple · Developer ID: …" or "Not signed".
- If **ClamAV** is installed (`brew install clamav`, then `freshclam`), every such download is also scanned. A threat or an unsigned app sends a notification.

**Always:** every finished download carries the macOS quarantine flag, so Gatekeeper and XProtect check files again when you open them. Nexus never opens, mounts or runs what it downloads.

## Updates

Nexus checks for updates **about once a day**. It reads the update feed of the newest release on this GitHub repository (`appcast.xml`).

- When there's a new version, a window shows the release notes, with **Install Update** and **Skip This Version** buttons.
- Every update is signed with the project's Ed25519 key. Nexus installs it only if the signature verifies.
- Turn automatic checks off, or click **Check Now**, in **Settings → Privacy → Updates**.

Updates use [Sparkle](https://sparkle-project.org), which is free and open source. No account is needed.

## Privacy and network connections

Nexus has no telemetry, uploads nothing about your downloads or browsing, and keeps its data on your Mac. It connects only to:

| Connection | When |
|---|---|
| The servers of the files you download | When you add or accept a download |
| BitTorrent peers, trackers and DHT | For torrents you add. DHT starts at launch; turn it off in Settings → BitTorrent. |
| github.com | Update checks (about daily, can be turned off), and installing the site-video tools (yt-dlp, Deno) |
| ffmpeg.martin-riedl.de | Installing ffmpeg for site videos |
| Video sites | When you open a video or playlist in the picker |
| The page you ask to list files from | Batch Download → Find Files on This Page |
| Your router (UPnP/NAT-PMP) | Only if you turn on port mapping |

The full list is in **Settings → Privacy → Network Connections Nexus Makes** and in [docs/SECURITY.md](docs/SECURITY.md).

## Limitations

- **Signing:**
  - Not notarized by Apple (no Developer ID yet). You must allow the first launch once (see [Install](#install)).
  - After an update, macOS may ask once for your login password before Nexus can read a password or cookie it saved in your Keychain. Ad-hoc signed versions have no lasting signing identity, so the Keychain treats each version as a new app. Click **Always Allow**.
  - The Safari extension needs "Allow Unsigned Extensions" each time Safari starts.
- **Platform:** Apple silicon only, macOS 14 or later. No Intel, Windows or Linux builds.
- **Chromium extensions:** loaded unpacked, because they aren't in the Chrome Web Store. Chrome may show a "developer mode extensions" notice.
- **Firefox:** the add-on is loaded as a temporary add-on and must be loaded again after Firefox restarts. It's not on addons.mozilla.org.
- **Site videos:**
  - They depend on yt-dlp. When a site changes, downloads can fail until yt-dlp updates. Nexus updates it automatically and can switch to its nightly version.
  - YouTube may limit some qualities or ask to "confirm you're not a bot". Using your own browser session can help, if you allow it.
  - With **Prefer MP4** on, the default quality picks H.264 MP4 at each height where one exists. Above 1080p, YouTube offers only VP9/AV1, saved as WebM or MKV.
  - Not supported: DRM, live streams, and content behind logins you haven't allowed Nexus to use.
- **Playlists:**
  - At most 1,000 items are listed per playlist.
  - YouTube mixes ("Radio" lists starting with `RD`) aren't offered, because they change on every visit.
  - Private and deleted items are skipped.
- **Any-site videos:** they work where yt-dlp has an extractor or can read the player. Some players, especially DRM-protected ones, can't be read.
- **Folder pages:** pages that build their file list with JavaScript can't be read from their address. Use the browser extension's "Download links on this page" instead.
- **"Download this video" button:** on pages that use CSS zoom, the button can sit away from the player's corner. Drag it, or use the extension's popup.
- **Safety checks:** Nexus isn't an antivirus. Gatekeeper checks only apps, installers and disk images, and ClamAV scanning needs ClamAV installed.
- **Not tested with VoiceOver end to end.** Controls have accessibility labels, but a full VoiceOver pass hasn't been done.
- **Cookies:** Safari can't forward cookies, so downloads that need you to be signed in may fail from Safari.

## How 1.0.0 was tested

Version 1.0.0 (build 122) was tested on a Mac with Apple silicon and macOS 27, besides its automated tests (715 Swift tests and 70 extension tests, also run by CI). The full reports are in [QA/REAL_WORLD_TESTING](QA/REAL_WORLD_TESTING/FINAL_RELEASE_REPORT.md).

**Tested, with the downloaded files checked with ffprobe:**
- Install, update and launch; your data is kept.
- New Download (⌘N), with plain messages for addresses it can't use.
- The first-time install of the site-video tools, each checked against its checksum.
- The quality picker, and video and audio (M4A, MP3) downloads from YouTube, Dailymotion, Facebook, Instagram and X.
- Playlists and channels, and pages with several videos.
- Folder pages, and the warnings before risky downloads.
- Pause, resume and cancel.
- "Download this video" in Chrome, Brave and Firefox, from the button to the finished file.

**Not tested for 1.0.0:**
- VoiceOver end to end.
- Safari.
- ClamAV scanning.
- LinkedIn and other streaming players in the browser.
- Window resizing, and keyboard use beyond ⌘N.
- The "Waiting for GitHub" screen.

## Troubleshooting

| Problem | What to do |
|---|---|
| "NexusDownloadManager Not Opened" or "Apple could not verify…" | Allow it once in System Settings → Privacy & Security → **Open Anyway** (macOS 14: Control-click → Open). See [The first time you open it](#the-first-time-you-open-it). |
| "Update failed" or the app says it can't update | Make sure Nexus runs from Applications, not from the disk image or Downloads. If your user can't write to Applications, macOS asks for an administrator password. |
| The browser says "Nexus is not running" | Open Nexus. If it is running, open **Tools → Browser Integration** and click **Set Up** for that browser (the popup then says "Nexus isn't set up for this browser"). |
| Site video tools won't install: "Waiting for GitHub" | GitHub limits how often one network can ask for releases (60 requests an hour, shared by every app on the network). Leave the window open: Nexus retries automatically and never skips a check. |
| A video site fails with "The site changed" | Nexus updates yt-dlp automatically. Try again in a minute, or switch to the nightly channel in **Settings → Site Video**. |
| "requires you to be signed in" | The video is private or age-restricted. If you're signed in to that site in your browser and allowed cookies in the extension, choose **Retry Using My Browser Session**. |
| Downloads are slow | Raise **Connections** for the download, check the speed limits in Settings and any bandwidth schedules, and check your proxy settings. |
| Find Files on This Page finds nothing | The page builds its list with JavaScript. Use **Download links on this page** in the browser extension. |

Logs: Console.app, subsystem `com.nexusdm.NexusDownloadManager`.

## Uninstall

1. Quit Nexus (⌘Q).
2. Drag `/Applications/NexusDownloadManager.app` to the Trash.
3. Optionally, remove your data:
   - `~/Library/Application Support/NexusDownloadManager/` (the database, settings and site-video tools);
   - the browser helper files `com.nexusdm.native_host.json` in `~/Library/Application Support/<Browser>/NativeMessagingHosts/`;
   - the Keychain items named `com.nexusdm.NexusDownloadManager.*`, removed with Keychain Access.

Your downloaded files are never removed.

## Build from source

You need Xcode 26 or its Command Line Tools (Swift 6.3 or later) and Homebrew. CI builds with Xcode 26.6 (Swift 6.3); releases are built with Swift 6.4.

```bash
git clone https://github.com/zentura-agency/nexus-download-manager.git
cd nexus-download-manager
brew install cmake ninja boost node      # once
scripts/build-vendor.sh                  # once: static OpenSSL + libtorrent (2–5 minutes)
swift build && swift test                # build and run the tests
node --test BrowserExtensions/tests/     # browser extension tests
NEXUS_LIVE_TESTS=1 swift test --filter LiveSiteTests   # optional: real video sites, in a throwaway folder
scripts/build-release.sh                 # tests, app bundle, DMG and ZIP in dist/release/
scripts/install-latest.sh                # install the built DMG safely (keeps exactly one copy)
```

More in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/TESTING.md](docs/TESTING.md) and [docs/BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md).

## Contributing

Bug reports, ideas and pull requests are welcome. See **[CONTRIBUTING.md](CONTRIBUTING.md)**.

- Every change goes through a pull request. The `main` branch is protected: nobody can push to it directly or rewrite its history.
- A code owner reviews it, both CI checks must pass ("Browser extensions and scripts" and "Swift build and tests"), and only then is it merged.

Please report security problems privately, as described in **[SECURITY.md](SECURITY.md)**, not in public issues.

## License and third-party components

Nexus Download Manager is released under the **[MIT License](LICENSE)**.

**Built into the app:**

| Component | License |
|---|---|
| GRDB.swift | MIT |
| Sparkle | MIT |
| libtorrent-rasterbar | BSD-3-Clause |
| OpenSSL | Apache-2.0 |
| Boost (headers) | BSL-1.0 |

**Downloaded only when you install site-video support** (separate programs, not bundled or linked):

| Component | License |
|---|---|
| yt-dlp | GPLv3+ (yt-dlp's own code is Unlicense, but the macOS release that Nexus installs includes GPLv3+ code) |
| Deno | MIT |
| ffmpeg | GPL |
