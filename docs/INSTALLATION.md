# Installing Nexus Download Manager

Nexus Download Manager is a native macOS app for Apple silicon Macs (M1 and later) running **macOS 14 Sonoma or newer**.

## Install

1. Double-click **NexusDownloadManager.dmg**. A window opens showing the Nexus icon and an Applications folder.
2. Drag **NexusDownloadManager** onto **Applications**.
3. Eject the “Nexus Download Manager” disk (drag it to the Trash or press ⌘E in Finder).
4. Open **Applications** and double-click **NexusDownloadManager**.

### First launch of a build that isn't notarized

Builds made without an Apple Developer ID certificate are ad-hoc signed and not notarized. The first time you open one, macOS Gatekeeper blocks it:

1. In Finder, open Applications, **Control-click** (or right-click) NexusDownloadManager and choose **Open**.
2. In the dialog, click **Open** again.

If macOS only offers “Move to Trash”, open **System Settings → Privacy & Security**, scroll to *Security*, and click **Open Anyway** next to the Nexus message. You only need to do this once.

Notarized releases open normally with a double-click.

## What happens on first launch

- Nexus creates its private data folder at `~/Library/Application Support/NexusDownloadManager/` with the local SQLite database (`database.sqlite`).
- Downloads go to your **Downloads** folder by default, sorted into category subfolders (Programs, Videos, Music, Documents, Archives, Others). You can change this in **Settings → General**.
- No account, cloud service or remote database is used. Nothing is uploaded.
- macOS asks for permission only when a feature needs it: notifications (first completed download), and System Events automation (only if you schedule *Sleep* or *Shut down* after downloads finish).

## Browser integration (optional)

Open **Tools → Browser Integration** in the sidebar and follow the steps for your browser:

- **Google Chrome**: click *Install Native Host*, then *Reveal Extension Folder*. In Chrome open `chrome://extensions`, enable **Developer mode**, click **Load unpacked** and select the `chrome` folder.
- **Mozilla Firefox**: click *Install Native Host*, then in Firefox open `about:debugging#/runtime/this-firefox`, click **Load Temporary Add-on…** and choose `manifest.json` in the `firefox` folder.
- **Safari**: open **Safari → Settings → Extensions** and enable **Nexus Download Manager**. For ad-hoc signed builds first enable **Safari → Settings → Advanced → Show features for web developers**, then **Develop → Allow Unsigned Extensions** (Safari resets this when it quits).

See `BROWSER_INTEGRATION.md` inside the app (Contents/Resources) for details.

## Uninstall

1. Quit Nexus (menu bar icon → Quit, or ⌘Q).
2. Drag `/Applications/NexusDownloadManager.app` to the Trash.
3. Optional — remove local data: `~/Library/Application Support/NexusDownloadManager/`, and the browser host manifests `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.nexusdm.native_host.json` and `~/Library/Application Support/Mozilla/NativeMessagingHosts/com.nexusdm.native_host.json`.
4. Saved passwords and cookies are in the login Keychain under `com.nexusdm.NexusDownloadManager.*`. Delete them with Keychain Access if you want.

Your downloaded files are never removed by uninstalling.
