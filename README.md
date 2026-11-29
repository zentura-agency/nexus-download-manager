# Nexus Download Manager

[![CI](https://github.com/zentura-agency/nexus-download-manager/actions/workflows/ci.yml/badge.svg)](https://github.com/zentura-agency/nexus-download-manager/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/zentura-agency/nexus-download-manager?sort=semver)](https://github.com/zentura-agency/nexus-download-manager/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**A fast, free download manager for Macs with Apple silicon.**

Nexus makes big downloads faster and more reliable. It can pause and resume them, and it picks up where it left off after a restart. It saves videos and music from YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn and many other sites, in the quality you choose. It also downloads torrents. A small add-on for your web browser sends downloads and videos straight to Nexus.

Everything stays on your Mac. There's no account, no subscription, no ads and no tracking.

> **[⬇ Download Nexus for Mac](https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/NexusDownloadManager.dmg)** · version 1.0.0 · free · macOS 14 or later · Apple silicon (M1 or later)

---

## Contents

1. [Key features](#key-features)
2. [Download Nexus](#download-nexus)
3. [Installation guide](#installation-guide)
4. [First-time setup](#first-time-setup)
5. [Browser integration guide](#browser-integration-guide)
6. [How to use Nexus](#how-to-use-nexus)
7. [Troubleshooting and frequently asked questions](#troubleshooting-and-frequently-asked-questions)
8. [Updating Nexus](#updating-nexus)
9. [System requirements](#system-requirements)
10. [Known limitations](#known-limitations)
11. [Technical documentation and developer information](#technical-documentation-and-developer-information)

---

## Key features

| | |
|---|---|
| **Faster downloads** | Splits each file into up to 32 parts that download at the same time (8 by default). |
| **Pause and resume** | Pause any download and continue later, even after a restart or a lost connection. Failed parts are retried automatically. |
| **Videos and music from websites** | YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn and many other sites. Choose the quality, or save just the audio as M4A or MP3. |
| **Whole playlists and channels** | Paste a playlist or channel address, tick the videos you want, and Nexus saves each one in a folder named after the playlist. |
| **Many files at once** | Paste a list of links, or a web page that lists files, and choose which ones to download. |
| **Browser add-on** | A "Download this video" button on web pages, "Download with Nexus" in the right-click menu, and optional automatic hand-over of your browser's downloads. |
| **Torrents** | Magnet links and .torrent files, with a choice of files, sequential download and seeding limits. |
| **Safety checks** | A warning before risky downloads such as programs from unknown sites, and an Apple security check after a program downloads. |
| **Queues and schedules** | Run downloads one after another, set speed limits, or start downloads at night. |
| **Private by design** | No account, no cloud, no telemetry. Passwords and cookies stay in your Mac's Keychain. |
| **Updates itself** | Nexus checks for new versions about once a day and installs them when you agree. |

---

## Download Nexus

### Which file should I download?

Download **`NexusDownloadManager.dmg`**. It's the recommended file for everyone.

| File | What it is | Do you need it? |
|---|---|---|
| **[NexusDownloadManager.dmg](https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/NexusDownloadManager.dmg)** | The installer disk image | **Yes, download this one** |
| [NexusDownloadManager-ARM64.zip](https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/NexusDownloadManager-ARM64.zip) | The same app in a ZIP file. Nexus's own updater uses it | No |
| [SHA256SUMS.txt](https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/SHA256SUMS.txt) | Fingerprints to check that your download is intact | Optional |
| `appcast.xml` | The update list that installed copies read | No |

The links above always point to the newest version. You can also open the **[Releases page](https://github.com/zentura-agency/nexus-download-manager/releases/latest)** and click `NexusDownloadManager.dmg` under **Assets**. You don't need a GitHub account.

The current version is **[1.0.0](https://github.com/zentura-agency/nexus-download-manager/releases/tag/v1.0.0)** (build 122).

**Not sure your Mac is supported?** Open the Apple menu  → **About This Mac**. If it says **Chip: Apple M1** (or M2, M3, M4…) and **macOS 14** or later, Nexus works on it. Macs with an Intel processor are not supported.

<details>
<summary><b>Optional, for advanced users: check that the download is intact</b></summary>

Open Terminal in the folder where you saved both `NexusDownloadManager.dmg` and `SHA256SUMS.txt`, then run:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

The line for the DMG should end in `OK` (the ZIP line says "No such file" if you didn't download the ZIP, which is fine).
</details>

---

## Installation guide

It takes about two minutes.

### Step 1: Open the downloaded file

Open your **Downloads** folder and double-click **`NexusDownloadManager.dmg`**. A window opens showing the Nexus app and your Applications folder.

### Step 2: Copy Nexus to Applications

Drag the **NexusDownloadManager** icon onto the **Applications** folder icon in the same window.

### Step 3: Eject the installer

In Finder's sidebar, click the eject button ⏏ next to **Nexus Download Manager** (or select it and press ⌘E). You can then move `NexusDownloadManager.dmg` to the Trash.

> Always start Nexus from your **Applications** folder, not from the installer window or from Downloads. Otherwise it can't update itself.

### Step 4: Open Nexus for the first time

Open **Applications** and double-click **NexusDownloadManager**.

The first time, macOS shows a warning. That's expected: Nexus is free, open-source software, and it isn't yet registered with Apple's paid developer program, so macOS can't confirm who made it. You allow it once, for this one app only. You don't need to change any other security setting, and you shouldn't.

**On macOS 15 Sequoia and later:**

1. macOS says it "could not verify" NexusDownloadManager. Click **Done**. Don't click Move to Trash.
2. Open the Apple menu  → **System Settings** → **Privacy & Security**.
3. Scroll down to **Security**. Next to the message about NexusDownloadManager, click **Open Anyway**.
4. Confirm with your password or Touch ID.
5. A last dialog appears. Click **Open Anyway** again.

The **Open Anyway** button stays for about an hour after the warning. If you don't see it, open Nexus again first, then go back to Privacy & Security.

**On macOS 14 Sonoma:**

1. In **Applications**, hold the **Control** key and click **NexusDownloadManager** (or right-click it).
2. Choose **Open**.
3. In the dialog, click **Open**.

You only do this once. Later updates that Nexus installs itself don't ask again.

---

## First-time setup

Nexus works right away. There's nothing to configure. A few things are good to know:

- **Where your files go:** into your **Downloads** folder, sorted into folders such as Videos, Music, Documents, Archives and Programs. To change this, open **Nexus → Settings** (⌘,) → **General**.
- **Notifications:** macOS asks once whether Nexus may send notifications, when your first download finishes. Click **Allow** to be told when downloads finish.
- **Other permissions:** Nexus asks only when a feature needs them. For example, it asks to control System Events only if you choose to put the Mac to sleep or shut it down after downloads finish.
- **Video tools (first video download only):** the first time you download a video or music from a website, Nexus shows **Install site video support** and asks before installing three free helper tools. They take about 130 MB:
  - **yt-dlp** reads video websites;
  - **Deno** is needed for YouTube;
  - **ffmpeg** joins video and sound, and makes MP3 files.

  Click **Install and Continue**. Nexus downloads them from their official sources, checks each one's published fingerprint before using it, and keeps them up to date. If you click **Cancel**, nothing is installed. Ordinary file downloads don't need these tools. You can manage or remove them in **Settings → Site Video**.
- **Browser add-on (optional):** to download from your browser with one click, follow the [Browser integration guide](#browser-integration-guide).
- **Your data:** downloads, settings and history are kept on your Mac in `~/Library/Application Support/NexusDownloadManager/`. Passwords and cookies you give Nexus are kept in your Keychain.

---

## Browser integration guide

The Nexus browser add-on (an "extension") connects your browser to the Nexus app. With it you can:

- click **Download this video** on a video in a web page;
- right-click a link and choose **Download with Nexus**;
- let Nexus take over downloads that your browser starts (optional);
- download a whole playlist, or all the links on a page, from the add-on's toolbar button.

The add-on comes with Nexus. You don't download it separately.

### Which browsers are supported?

| Browser | Status for 1.0.0 | Notes |
|---|---|---|
| **Google Chrome** | ✅ **Supported and tested** | Tested end to end: button, Nexus, quality choice, finished download |
| **Brave** | ✅ **Supported and tested** | Same add-on as Chrome |
| **Mozilla Firefox** (128 or later) | ✅ **Supported and tested** | Loaded as a "temporary add-on": add it again after each Firefox restart |
| **Microsoft Edge** | ⚠️ **Should work, not verified** | Same add-on as Chrome, and Nexus connects to Edge, but it wasn't tested for 1.0.0 |
| Arc, Vivaldi, Opera, Chromium | ⚠️ **Should work, not verified** | Chrome-family browsers. Nexus connects to them, but they weren't tested |
| **Safari** | 🧪 **Experimental** | Built into the app, but Safari switches it off every time Safari quits, it can't take over Safari's own downloads, and it wasn't tested for 1.0.0 |
| Other browsers | ❌ Not supported | |

None of the add-ons is in the Chrome Web Store or on Firefox Add-ons yet. That's why the steps below load the add-on from the Nexus app itself.

### Before you start (all browsers)

1. Open **Nexus**.
2. In the left sidebar, under **Tools**, click **Browser Integration**.
3. Under **Browsers on This Mac**, find your browser. If it says **Not connected**, click **Set Up**. When it says **Connected**, Nexus and the browser can talk to each other. (Nexus normally does this by itself when it starts.)
4. Keep this screen open. Its **Reveal Extension Folder** button shows you the add-on's folder in Finder, which you'll need below.

The add-on's folders are inside the Nexus app:

| For | Folder |
|---|---|
| Chrome, Brave, Edge and other Chrome-family browsers | `/Applications/NexusDownloadManager.app/Contents/Resources/BrowserExtensions/chrome` |
| Firefox | `/Applications/NexusDownloadManager.app/Contents/Resources/BrowserExtensions/firefox` |

> **Tip for choosing the folder:** when the browser's file window opens, press **⌘⇧G** (Command-Shift-G), paste the folder path from the table above, and press Return. Or drag the folder from the Finder window that **Reveal Extension Folder** opened into the browser's file window.

### Google Chrome

**Install the add-on:**

1. In Chrome, type `chrome://extensions` in the address bar and press Return.
2. Turn on **Developer mode** (the switch in the top-right corner). This lets Chrome load add-ons that aren't in the Chrome Web Store. It doesn't change anything else.
3. Click **Load unpacked** (top left).
4. Choose the **chrome** folder (see [Before you start](#before-you-start-all-browsers)) and click **Select**.
5. **Nexus Download Manager 1.0.0** now appears in the list, with its switch turned on.
6. Optional: click the puzzle-piece icon 🧩 in Chrome's toolbar, then the pin next to **Nexus Download Manager**, so its button is always visible.

![Chrome's extensions page with Developer mode on and Nexus Download Manager loaded](docs/images/chrome-extensions-page.png)

Chrome may show a notice about "developer mode extensions" from time to time. That's normal for add-ons that aren't in the Web Store. Keep the add-on enabled.

**Check that it works:** click the Nexus button in the toolbar. The small window should say **Connected to Nexus**. In Nexus, the Google Chrome card under **Browser Integration** then shows **Last seen** and **Extension 1.0.0**.

### Brave

Brave uses the Chrome add-on.

1. In Brave, type `brave://extensions` in the address bar and press Return.
2. Turn on **Developer mode** (top-right corner).
3. Click **Load unpacked** and choose the **chrome** folder (see [Before you start](#before-you-start-all-browsers)).
4. **Nexus Download Manager** appears in the list.
5. Optional: pin it from the puzzle-piece menu 🧩 in the toolbar.

**Check that it works:** click the Nexus button in the toolbar. It should say **Connected to Nexus**.

### Mozilla Firefox

Firefox needs version 128 or later. Firefox loads the add-on as a **temporary add-on**: it works normally, but Firefox removes it when it quits, so you add it again after each restart.

1. In Firefox, type `about:debugging#/runtime/this-firefox` in the address bar and press Return. (Or open `about:debugging` and click **This Firefox** on the left.)
2. Click **Load Temporary Add-on…**.
3. Open the **firefox** folder (see [Before you start](#before-you-start-all-browsers)), select the file **manifest.json**, and click **Open**.
4. **Nexus Download Manager** appears under **Temporary Extensions**.
5. Optional: click the puzzle-piece icon in the toolbar, then the gear next to Nexus, and choose **Pin to Toolbar**.

No developer setting is needed.

**Check that it works:** click the Nexus button in the toolbar. It should say **Connected to Nexus**.

### Microsoft Edge (should work, not verified)

Edge uses the Chrome add-on. These steps follow Edge's standard way of loading an add-on, but they weren't tested for Nexus 1.0.0.

1. In Edge, type `edge://extensions` in the address bar and press Return.
2. Turn on **Developer mode** (a switch on the extensions page).
3. Click **Load unpacked** and choose the **chrome** folder (see [Before you start](#before-you-start-all-browsers)).
4. Check that **Nexus Download Manager** appears and is turned on, then click its toolbar button. It should say **Connected to Nexus**. If it says **Nexus isn't set up for this browser**, click **Set Up** next to Microsoft Edge in Nexus under **Browser Integration**.

Arc (`arc://extensions`), Vivaldi (`vivaldi://extensions`), Opera (`opera://extensions`) and Chromium (`chrome://extensions`) work the same way, and aren't verified either.

### Safari (experimental)

The Safari add-on is built into the Nexus app, so there's nothing to load. Safari only lets you use it after you allow unsigned add-ons, and it switches that permission off every time Safari quits.

1. In Safari, open **Safari → Settings → Advanced** and turn on **Show features for web developers**.
2. Allow unsigned add-ons. On recent Safari versions: **Safari → Settings → Developer** → turn on **Allow unsigned extensions**. On older versions: the **Develop** menu → **Allow Unsigned Extensions**. Enter your password if asked.
3. Open **Safari → Settings → Extensions** and turn on **Nexus Download Manager**.

Repeat step 2 each time you restart Safari. In Safari the add-on can't take over Safari's own downloads and can't pass on cookies. Use the right-click menu or the toolbar button instead. This needs a signed build to work smoothly, which Nexus doesn't have yet (see [Known limitations](#known-limitations)).

### Using the add-on

**Download a video with the "Download this video" button:**

1. Open a page with a video, for example a YouTube video, and start playing it.
2. A small **Download this video** button appears in the top-right corner of the video. On small players it's just a download icon.
3. Click it. A panel opens with the video's title. Click **Download this video**.
4. Nexus opens a **Download Video** window. Choose **Video** or **Audio only**, pick a quality, and click **Download**.

| The button and panel on a web page | The window Nexus opens |
|---|---|
| ![The Download this video button and its panel over a YouTube video](docs/images/download-this-video-button.png) | ![Nexus's Download Video window with quality choices](docs/images/quality-picker.png) |

You can drag the button aside if it covers something. The **×** hides it on that page. You can switch the button off in the add-on's **Settings** (toolbar button → **Settings** → **Show a download button on videos**).

**Send files and links to Nexus:**

- **Right-click a link** (or an image, video or page) and choose **Download with Nexus**.
- **Right-click a page** and choose **Download all links with Nexus**, or click the toolbar button and choose **Download links on this page**. Nexus lists the links and you tick the ones you want.
- **On a playlist page** (YouTube playlist or channel, Dailymotion playlist), the toolbar button offers **Download this playlist**.
- **Take over the browser's downloads (optional):** in the toolbar button's window, turn on **Capture downloads in this browser**. Files your browser starts downloading then go to Nexus instead. Choose which file types, sites and sizes Nexus takes in **Nexus → Settings → Browser**. If Nexus isn't running, the browser simply downloads the file itself. Private and incognito windows are never taken over.

**Signed-in downloads and cookies:** some files need you to be logged in to the website. Only if you click **Allow** under **Signed-in downloads** in the toolbar window does the add-on send that website's cookies to Nexus, and only with that download. They're never sent anywhere else, never from private windows, and Nexus keeps them in your Keychain.

### When the add-on doesn't work

| What you see | What to do |
|---|---|
| The toolbar window says **Nexus is not running** | Open Nexus, then click **Test again** in the toolbar window. |
| **Nexus isn't set up for this browser** or **Not set up for this browser** | In Nexus, open **Browser Integration** (sidebar, under Tools) and click **Set Up** next to your browser. Then restart the browser. |
| **This browser is disabled in Nexus settings** or **Integration is turned off for this browser in Nexus** | In Nexus, under **Browser Integration**, turn on the **Enabled** switch on your browser's card. |
| No **Download this video** button appears | Start playing the video first. Check that **Show a download button on videos** is on in the add-on's Settings. Reload the page. Some players hide their video and offer nothing to download. |
| The add-on disappeared from Firefox | Firefox removes temporary add-ons when it quits. Load it again ([Firefox steps](#mozilla-firefox)). |
| The add-on disappeared from Safari | Safari turns off unsigned add-ons when it quits. Allow them again ([Safari steps](#safari-experimental)). |
| Downloads aren't taken over | Check **Capture downloads in this browser** in the toolbar window, and the file types and sites in **Nexus → Settings → Browser**. Private windows are never taken over. |
| A download that needs your login fails in Nexus | Allow **Signed-in downloads** in the toolbar window, then try again. |
| Chrome says the add-on is "corrupted" or shows errors | Remove it on the extensions page, then load it again with **Load unpacked**. |

### Updating or reinstalling the add-on

- **When Nexus updates,** the add-on files inside the app are replaced too:
  - **Chrome, Brave, Edge and other Chrome-family browsers:** open the extensions page (`chrome://extensions`, `brave://extensions`, `edge://extensions`) and click the circular **reload** arrow ↻ on the Nexus card.
  - **Firefox:** loads the new version the next time you add it.
  - **Safari:** updates with the app.
- **To reinstall:** click **Remove** on the Nexus card on the extensions page, then follow the steps for your browser again.
- **To remove it completely:** remove it from the browser's extensions page. In Nexus, under **Browser Integration**, you can also click **Uninstall Host** to disconnect that browser.

---

## How to use Nexus

### Download a file

1. Copy the link of the file you want (right-click it in your browser → **Copy Link**).
2. In Nexus, press **⌘N** (or choose **File → New Download…**). If you just copied a link, Nexus offers to use it. Otherwise paste it into the **URL** field.
3. Click **Download**.

Watch the progress in **All Downloads**. Select a download and press **⌘I** to see its details: its parts, speed and safety check.

### Download a video or music from a website

1. Copy the address of the video page (for example from YouTube's **Share → Copy**).
2. Press **⌘N** in Nexus, paste the address, and click **Download**. Or use the [browser button](#using-the-add-on).
3. In the **Download Video** window:
   - choose **Video** and a quality (the best comes first, for example 1080p, 720p…);
   - or choose **Audio only** and **M4A** or **MP3** to keep just the sound.
4. Click **Download**.

The first time, Nexus asks to install its video tools ([First-time setup](#first-time-setup)).

**On other websites:** paste the page's address in **⌘N** and click **Find Videos on This Page**. If the page has several videos, Nexus lets you choose.

**Nexus never downloads:**
- copy-protected video (DRM), such as Netflix, Disney+ or Prime Video;
- live streams;
- private or members-only videos, unless you choose to use your own sign-in for a site. Nexus asks first, and your sign-in stays on your Mac.

Only download what you're allowed to save. Many websites' terms limit downloading.

### Download a whole playlist or channel

1. Copy the address of a YouTube playlist (`youtube.com/playlist?list=…`), a YouTube channel (`youtube.com/@name`) or a Dailymotion playlist.
2. Press **⌘N**, paste it, and click **Download**.
3. Nexus lists the videos (up to 1,000). Tick the ones you want, choose video or audio and a quality, and click **Download**.

Each video is saved as its own numbered download, in a folder named after the playlist.

### Download many files at once

Press **⌘B** (**Batch Download**), then either:

- paste many links, one per line. `file[01-20].zip` becomes 20 links;
- or paste the address of a page that lists files, and click **Find Files on This Page**. Untick what you don't want, or switch whole file types on and off.

If a page builds its list with scripts, Nexus can't read it from its address. Use **Download links on this page** in the browser add-on instead.

### Download torrents

- Press **⌘O** to open a `.torrent` file, or **⇧⌘M** to add a magnet link.
- Choose which files to download, then follow them under **BitTorrent** in the sidebar.
- Set upload limits and when to stop sharing in **Settings → BitTorrent**.

### Pause, resume and organize

- **Pause or resume** a download with its buttons, or everything with **⇧⌘P** / **⇧⌘R**.
- **Retry** a failed download with **⌘R**.
- **Queues and schedules:** in the sidebar under **Tools**, **Scheduler** starts and stops downloads at set times and limits speed by time of day. A queue can put the Mac to sleep or shut it down when it finishes. Nexus asks first, with a countdown you can cancel.
- **Speed limits:** per download, or for everything with **Global speed limit** in **Settings → Downloads**.

### Download safety

Nexus is **not an antivirus**. It adds checks around your downloads, and macOS does the rest.

**Before a download** (**Settings → Privacy → Download Safety**), Nexus asks before it downloads a **program or installer** (`.dmg`, `.pkg`, `.app`, `.exe`, scripts…):
- from a site you haven't downloaded from before;
- over an unencrypted `http` connection;
- from a bare IP address or a look-alike web address;
- with a name that hides what it really is, such as `invoice.pdf.exe`.

Archives and Office files with macros from new sites get a note. **Trust this site** turns the warnings off for one site.

**After a program, installer, disk image or archive downloads:**
- **Apple's Gatekeeper** checks whether it's signed and approved by Apple. The details panel (⌘I) shows the result, for example "Notarized by Apple" or "Not signed".
- If you have installed **ClamAV** (a free virus scanner), Nexus also scans it. A threat or an unsigned app sends a notification.

**Always:** every finished download is marked as coming from the internet, so macOS checks it again when you open it. Nexus never opens, mounts or runs what it downloads.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘N | New Download |
| ⌘B | Batch Download |
| ⌘O | Open Torrent |
| ⇧⌘M | Add Magnet Link |
| ⌘F | Find |
| ⇧⌘P / ⇧⌘R | Pause All / Resume All |
| ⌘R | Retry the selected downloads |
| ⌘⌫ | Remove the selected downloads from the list (the files stay) |
| ⌘I | Show or hide the Details panel |
| ⌘, | Settings |

---

## Troubleshooting and frequently asked questions

### Common problems

| Problem | What to do |
|---|---|
| "NexusDownloadManager Not Opened" or "Apple could not verify…" | Allow it once: **System Settings → Privacy & Security → Open Anyway** (macOS 14: Control-click → Open). See [Step 4](#step-4-open-nexus-for-the-first-time). |
| "Update failed", or Nexus says it can't update | Make sure Nexus runs from **Applications**, not from the installer window or Downloads. If your user can't change Applications, macOS asks for an administrator password. |
| The browser says "Nexus is not running" | Open Nexus. See [When the add-on doesn't work](#when-the-add-on-doesnt-work). |
| The video tools won't install: "Waiting for GitHub" | GitHub limits how often one network can download from it (60 times an hour, shared by every app on your network). Leave the window open. Nexus tries again by itself and never skips a safety check. |
| A video site fails with "The site changed" | Websites change often. Nexus updates its video tools automatically. Try again in a few minutes, or switch to the nightly version in **Settings → Site Video**. |
| "This video isn't available" | The video was removed or made private, or the link is wrong. Check the link in your browser. |
| "requires you to be signed in" | The video is private or age-restricted. If you're signed in to that site in your browser and allowed **Signed-in downloads** in the add-on, choose **Retry Using My Browser Session**. |
| Downloads are slow | Raise **Connections** for the download, and check **Global speed limit** in **Settings → Downloads** and any schedules under **Scheduler**. Also check your proxy settings. |
| Find Files on This Page finds nothing | The page builds its list with scripts. Use **Download links on this page** in the browser add-on. |
| macOS asks for your password to let Nexus use your Keychain after an update | Click **Always Allow**. See [Known limitations](#known-limitations). |

For more detail, open Console.app and search for `com.nexusdm.NexusDownloadManager`.

### Frequently asked questions

**Is Nexus free?** Yes. It's free and open-source software under the MIT License, with no ads, subscriptions or paid features.

**Why does macOS warn me when I first open it?** Apple shows this for apps that aren't registered with its paid developer program. Nexus isn't registered yet. You allow it once for Nexus only. You don't need to, and shouldn't, turn off Gatekeeper or any other protection.

**Does Nexus collect my data?** No. It has no telemetry and no account, and it doesn't upload anything about your downloads or browsing. It only connects to:

| Connection | When |
|---|---|
| The servers of the files you download | When you add or accept a download |
| BitTorrent peers, trackers and DHT | For torrents you add. DHT starts when Nexus starts; turn it off in **Settings → BitTorrent**. |
| github.com | Update checks (about daily, can be turned off), and installing the video tools (yt-dlp, Deno) |
| ffmpeg.martin-riedl.de | Installing ffmpeg for site videos |
| Video sites | When you open a video or playlist in the Download Video window |
| The page you ask to list files from | **Batch Download → Find Files on This Page** |
| Your router (UPnP/NAT-PMP) | Only if you turn on port mapping |

The full list is in **Settings → Privacy → Network Connections Nexus Makes** and in [docs/SECURITY.md](docs/SECURITY.md).

**Where are my downloads?** In your **Downloads** folder, in category folders. Right-click a download in Nexus and choose **Reveal in Finder**. Change the folder in **Settings → General**.

**Can I download from Netflix, Disney+, Spotify or similar?** No. These services protect their content with DRM, and Nexus never bypasses that.

**Does it work on an Intel Mac, Windows or Linux?** No. Nexus needs a Mac with Apple silicon.

**Do I need Terminal or Homebrew?** No. Everything is done in the app. The only optional extra that uses Homebrew is the ClamAV virus scanner.

**Is my browser's sign-in safe?** The add-on sends a website's cookies to Nexus only if you click **Allow**, only with that download, and never from private windows. Nexus stores them in your Keychain.

---

## Updating Nexus

**Automatic (recommended):** Nexus checks for new versions about once a day.

1. When there's a new version, a window shows what's new, with **Install Update** and **Skip This Version**.
2. Click **Install Update**. Nexus downloads it, checks its digital signature, and restarts.

Your downloads, settings and history are kept. To check right away, or to turn automatic checks off, open **Settings → Privacy** → **Updates** → **Check Now** / **Check for updates automatically**. Updates use [Sparkle](https://sparkle-project.org), a free and widely used update system. No account is needed.

**By hand:**

1. Download the newest [NexusDownloadManager.dmg](https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/NexusDownloadManager.dmg).
2. Quit Nexus (**⌘Q**).
3. Open the DMG and drag **NexusDownloadManager** onto **Applications**. Choose **Replace**.

Your downloads, settings and history stay, because they're stored in your user Library, not inside the app. After an update, reload the browser add-on ([see how](#updating-or-reinstalling-the-add-on)).

### Removing Nexus

1. Quit Nexus (⌘Q).
2. Drag **NexusDownloadManager** from **Applications** to the Trash.
3. Optional, to remove your Nexus data as well:
   - the folder `~/Library/Application Support/NexusDownloadManager/` (database, settings and video tools);
   - the browser connector files `com.nexusdm.native_host.json` in `~/Library/Application Support/<Browser>/NativeMessagingHosts/`;
   - Keychain items named `com.nexusdm.NexusDownloadManager.*` (open Keychain Access to remove them).
4. Remove the add-on from your browsers' extensions pages.

Your downloaded files are never removed.

---

## System requirements

| | |
|---|---|
| Mac | Apple silicon (M1 or later). Intel Macs are not supported. |
| macOS | 14 Sonoma or later |
| Disk space | About 40 MB for the app, and about 130 MB more for the optional video tools |
| Internet | Needed for downloading. The video tools and updates come from GitHub. |
| Browsers (optional) | Chrome, Brave or Firefox 128+ (tested). Edge and other Chrome-family browsers (not verified). Safari (experimental). See [Which browsers are supported?](#which-browsers-are-supported) |

---

## Known limitations

- **Not notarized by Apple yet.** Nexus doesn't have an Apple Developer ID, so you allow the first launch once ([Step 4](#step-4-open-nexus-for-the-first-time)).
- **Keychain after updates.** After an update, macOS may ask once for your login password before Nexus can read a password or cookie it saved. Without a lasting signing identity, the Keychain treats each version as a new app. Click **Always Allow**.
- **Browser add-ons aren't in the stores.** Chrome-family browsers load them with Developer mode and may show a "developer mode extensions" notice. Firefox removes the temporary add-on when it quits. Safari needs **Allow unsigned extensions** each time it starts, can't hand over its own downloads, and can't pass on cookies.
- **Apple silicon only.** No Intel, Windows or Linux versions.
- **Video websites change.** When a site changes, video downloads can fail until yt-dlp is updated. Nexus updates it automatically and can switch to its nightly version. YouTube sometimes limits qualities or asks to "confirm you're not a bot". With **Prefer MP4** on, the default quality is H.264 MP4 where it exists. Above 1080p, YouTube offers only VP9/AV1, saved as WebM or MKV.
- **Not supported:** DRM-protected video, live streams, and content behind logins you haven't allowed Nexus to use.
- **Playlists:** at most 1,000 videos are listed. YouTube mixes ("Radio" lists starting with `RD`) aren't offered, because they change on every visit. Private and deleted videos are skipped.
- **Other video sites** work where yt-dlp can read the page or the player. Some players, especially copy-protected ones, can't be read.
- **File-list pages** that build their list with scripts can't be read from their address. Use the add-on's **Download links on this page**.
- **"Download this video" button:** on pages that use CSS zoom, the button can sit away from the video's corner. Drag it, or use the add-on's toolbar button.
- **Safety checks:** Nexus isn't an antivirus. Gatekeeper checks only apps, installers and disk images, and virus scanning needs ClamAV.
- **Accessibility:** controls have VoiceOver labels, but Nexus hasn't been tested with VoiceOver end to end.

---

## Technical documentation and developer information

The sections below are for developers and contributors. You don't need them to use Nexus.

### How 1.0.0 was tested

Version 1.0.0 (build 122) was tested on a Mac with Apple silicon, besides its automated tests (715 Swift tests and 70 browser add-on tests, also run by CI on every change). The full reports are in [QA/REAL_WORLD_TESTING](QA/REAL_WORLD_TESTING/FINAL_RELEASE_REPORT.md).

**Tested, with the downloaded files checked with ffprobe:**
- Install, update and launch; your data is kept.
- New Download (⌘N), with plain messages for addresses it can't use.
- The first-time install of the video tools, each checked against its checksum.
- The quality picker, and video and audio (M4A, MP3) downloads from YouTube, Dailymotion, Facebook, Instagram and X.
- Playlists and channels, and pages with several videos.
- File-list pages, and the warnings before risky downloads.
- Pause, resume and cancel.
- "Download this video" in Chrome, Brave and Firefox, from the button to the finished file.

**Not tested for 1.0.0:**
- VoiceOver end to end.
- Safari, Edge and other Chrome-family browsers.
- ClamAV scanning.
- LinkedIn and other streaming players in the browser.
- Window resizing, and keyboard use beyond ⌘N.
- The "Waiting for GitHub" screen.

### Build from source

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

### Documentation

| Document | Contents |
|---|---|
| [docs/INSTALLATION.md](docs/INSTALLATION.md) | Installation guide shipped inside the DMG |
| [docs/BROWSER_INTEGRATION.md](docs/BROWSER_INTEGRATION.md) | How the browser add-ons, the native host and the app talk to each other |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Modules and how they fit together |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Setting up a development environment |
| [docs/TESTING.md](docs/TESTING.md) | Test suites and how to run them |
| [docs/BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md) | Building, signing, releasing and the update feed |
| [docs/DOWNLOAD_ENGINE.md](docs/DOWNLOAD_ENGINE.md), [docs/BITTORRENT_ENGINE.md](docs/BITTORRENT_ENGINE.md), [docs/DATABASE.md](docs/DATABASE.md), [docs/SITE_VIDEO_DESIGN.md](docs/SITE_VIDEO_DESIGN.md) | Engine and storage internals |
| [docs/SECURITY.md](docs/SECURITY.md) | Security design and every network connection |
| [CHANGELOG.md](CHANGELOG.md) | What changed in each version |

### Contributing

Bug reports, ideas and pull requests are welcome. See **[CONTRIBUTING.md](CONTRIBUTING.md)**.

- Every change goes through a pull request. The `main` branch is protected: nobody can push to it directly or rewrite its history.
- A code owner reviews it, both CI checks must pass ("Browser extensions and scripts" and "Swift build and tests"), and only then is it merged.

Please report security problems privately, as described in **[SECURITY.md](SECURITY.md)**, not in public issues.

### License and third-party components

Nexus Download Manager is released under the **[MIT License](LICENSE)**.

**Built into the app:**

| Component | License |
|---|---|
| GRDB.swift | MIT |
| Sparkle | MIT |
| libtorrent-rasterbar | BSD-3-Clause |
| OpenSSL | Apache-2.0 |
| Boost (headers) | BSL-1.0 |

**Downloaded only when you install video support** (separate programs, not bundled or linked):

| Component | License |
|---|---|
| yt-dlp | GPLv3+ (yt-dlp's own code is Unlicense, but the macOS release that Nexus installs includes GPLv3+ code) |
| Deno | MIT |
| ffmpeg | GPL |
