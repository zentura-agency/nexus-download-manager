# Installing Nexus Download Manager

Nexus Download Manager is a native macOS app for Macs with Apple silicon (M1 or later) running **macOS 14 Sonoma or newer**.

## Install

1. Open **NexusDownloadManager.dmg**. A window opens showing the Nexus icon and an Applications folder.
2. Drag **NexusDownloadManager** onto **Applications**.
3. Eject the "Nexus Download Manager" disk: select it in Finder and press ⌘E.
4. Open **Applications** and open **NexusDownloadManager**.

Always run Nexus from the Applications folder, not from the disk image or the Downloads folder. Otherwise macOS runs it from a temporary read-only location, and Nexus can't update itself.

### Opening it for the first time

Releases are ad-hoc signed and **not notarized by Apple**, because the project has no paid Apple Developer ID. The first time you open one, macOS blocks it. You allow it once.

**macOS 15 Sequoia and later:**

1. Open NexusDownloadManager. macOS says it "could not verify" the app. Click **Done**. Don't click Move to Trash.
2. Open **System Settings → Privacy & Security** and scroll down to *Security*.
3. Next to the message about NexusDownloadManager, click **Open Anyway**, then confirm with your password or Touch ID.
4. In the next dialog, click **Open Anyway** again.

The **Open Anyway** button appears for about an hour after macOS blocks the app. If you don't see it, open the app once more and go back to Privacy & Security.

**macOS 14 Sonoma:** in Applications, Control-click (or right-click) NexusDownloadManager, choose **Open**, then click **Open** in the dialog.

You only need to do this once. Updates that Nexus installs itself don't ask again.

## What happens on first launch

- Nexus creates its data folder at `~/Library/Application Support/NexusDownloadManager/`. It holds the local SQLite database, logs and the optional site-video tools.
- Downloads go to your **Downloads** folder by default, sorted into category folders (Videos, Music, Documents, Archives, Programs, Others). Change this in **Settings → General**.
- No account, cloud service or remote database is used. Nothing about your downloads or browsing is uploaded.
- macOS asks for permission only when a feature needs it:
  - notifications, at your first completed download;
  - automation of System Events, only if you schedule *Sleep* or *Shut down* after downloads finish.
- Update checks are on: about once a day, Nexus reads the update feed on GitHub. Turn them off in **Settings → Privacy → Updates**.

## Videos from YouTube and other sites (optional)

The first time you download a video from a site, Nexus asks before installing three free tools: **yt-dlp**, **Deno** and **ffmpeg**. They come from their official releases, and each one is checked against its published checksum before use. They take about 130 MB. Manage or remove them in **Settings → Site Video**.

## Browser integration (optional)

Open **Tools → Browser Integration** in the sidebar. Nexus registers its browser helper with every browser it finds and shows the steps for each browser:

- **Chrome, Brave, Edge, Arc, Vivaldi, Opera, Chromium:**
  1. Click **Reveal Extension Folder**.
  2. In the browser, open `chrome://extensions` (Brave: `brave://extensions`) and turn on **Developer mode**.
  3. Click **Load unpacked** and choose the `chrome` folder.
- **Firefox:** open `about:debugging#/runtime/this-firefox`, click **Load Temporary Add-on…** and choose `manifest.json` in the `firefox` folder. Firefox removes temporary add-ons when it quits, so load it again after a restart.
- **Safari:**
  1. Open **Safari → Settings → Advanced** and turn on **Show features for web developers**.
  2. Choose **Develop → Allow Unsigned Extensions**. Safari resets this when it quits.
  3. Open **Safari → Settings → Extensions** and turn on **Nexus Download Manager**.

## Updating

When a new version is released, Nexus shows a window with the release notes and an **Install Update** button. Every update is signed, and Nexus installs it only if the signature checks out. To install a new DMG by hand instead, quit Nexus, drag the new app onto Applications and choose **Replace**. Your downloads, settings and history are kept.

## Uninstall

1. Quit Nexus (⌘Q, or Quit from the menu bar icon).
2. Drag `/Applications/NexusDownloadManager.app` to the Trash.
3. Optionally, remove your data:
   - `~/Library/Application Support/NexusDownloadManager/` (database, settings, logs and site-video tools);
   - the browser helper files named `com.nexusdm.native_host.json` in each browser's `NativeMessagingHosts` folder, for example `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/` and `~/Library/Application Support/Mozilla/NativeMessagingHosts/`;
   - the login Keychain items named `com.nexusdm.NexusDownloadManager.*` (saved passwords and cookies), using Keychain Access.

Uninstalling never removes your downloaded files.
