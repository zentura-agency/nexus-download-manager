# Browser integration

The Nexus browser extensions hand downloads, links and media from your web browser to Nexus Download Manager on your Mac. Everything stays on your Mac. The extensions talk only to the Nexus app, never to a server.

This guide is also included in the app bundle (`NexusDownloadManager.app/Contents/Resources/BROWSER_INTEGRATION.md`). Part 1 is for everyone. Part 2 is a technical reference for developers.

---

# Part 1 — Installing and using the extensions

## Supported browsers

| Family | Browsers | Extension |
|---|---|---|
| Chromium | Google Chrome (also Beta, Dev, Canary), Chromium, Microsoft Edge (also Beta, Dev, Canary), Brave (also Beta, Nightly), Vivaldi (also Snapshot), Opera (also Beta, Developer), Opera GX, Arc, Yandex Browser, and other Chromium-based browsers Nexus finds on your Mac (see below) | the bundled `chrome` extension |
| Firefox | Mozilla Firefox, Firefox Developer Edition, Firefox Nightly, LibreWolf | the bundled `firefox` extension |
| Safari | Safari | built into the app |

## What each browser can do

| Feature | Chromium family | Firefox family | Safari |
|---|---|---|---|
| Take over downloads you start in the browser | Yes | Yes | No (Safari doesn't allow it) |
| *Download with Nexus* in the right-click menu | Yes | Yes | Yes |
| *Download all links with Nexus* | Yes | Yes | Yes |
| Toolbar popup: send page, download all links, open Nexus | Yes | Yes | Yes |
| "Download this video / Download this audio" button on the page | Yes | Yes | Yes |
| Detect videos and audio on web pages | Yes | Yes | Yes (listed in the popup only) |
| Forward cookies for downloads that need you to be signed in | Yes, if you allow it | Yes, if you allow it | No |

When Nexus isn't running or declines a download, the browser keeps downloading the file as usual.

## Before you start

1. Install Nexus Download Manager in your **Applications** folder and open it once.
2. In Nexus, open **Tools → Browser Integration** in the sidebar.

When Nexus starts, it automatically registers its helper with Google Chrome and Firefox, and with every other supported Chromium or Firefox browser that is installed or has been used on this Mac. It does this at every launch, so the registration follows the app if you move it. You can turn this off in **Settings → Browser → Connect to installed browsers automatically**.

The helper only lets the browser talk to Nexus. **You still need to add the extension to each browser once**, as described below.

**Browsers on This Mac** (in Tools → Browser Integration) lists the supported browsers found on your Mac, shows whether each one is connected, and has a **Set Up** button:

- For Chromium and Firefox browsers, *Set Up* registers the helper, shows the bundled extension folder in Finder, and opens the browser's extensions page.
- For Safari, *Set Up* opens Safari's extension settings.

**Other Chromium-based browsers.** Nexus also looks for Chromium browser profiles of browsers it doesn't know by name. These appear in the list as "*Name* (Chromium-based)". Nexus connects them **only when you click Set Up**, never automatically. For these, Set Up only registers the helper; open the browser's extensions page yourself and load the `chrome` folder (*Reveal Extension Folder* on the Chrome card shows it). Some apps that embed a full Chromium browser may also show up this way; ignore them if they aren't browsers you use. UC Browser has no entry of its own; a Chromium-based UC Browser install shows up through this search.

Below that, there's a card for each browser family (Chrome, Firefox, Safari) with an on/off switch, *Install Host* / *Uninstall Host* and *Reveal Extension Folder*.

The extensions are bundled inside the app. If you move or replace the app, open Nexus once and load the extension again from its new location.

## Chrome, Edge, Brave, Vivaldi, Opera, Arc and other Chromium browsers

1. In Tools → Browser Integration → Browsers on This Mac, click **Set Up** next to your browser. Finder shows a folder named `chrome`, and the browser opens its extensions page (for example `chrome://extensions`, `edge://extensions`, `brave://extensions`).
2. Turn on **Developer mode** on the extensions page.
3. Click **Load unpacked** and choose the `chrome` folder that Finder showed.
4. Optional: pin **Nexus Download Manager** in the browser's toolbar.

The extension's ID is always `nmnhkajmgppenbhgoeaggdecmedfajkg`, which is the only ID the helper allows. Load the bundled folder as it is. A modified or repackaged copy gets a different ID and can't connect. Chrome needs to be version 116 or newer.

## Firefox, Firefox Developer Edition, Firefox Nightly, LibreWolf

1. In Tools → Browser Integration → Browsers on This Mac, click **Set Up** next to your browser. Finder shows a folder named `firefox`, and the browser opens `about:debugging#/runtime/this-firefox`.
2. Click **Load Temporary Add-on…** and select the **`manifest.json`** file in the `firefox` folder.

Firefox removes temporary add-ons when it quits, so repeat these steps after each restart. The add-on isn't signed by Mozilla, so Firefox doesn't allow a permanent install. Its ID is `nexus-download-manager@nexusdm.app`. Firefox needs to be version 128 or newer.

## Safari

The Safari extension is built into the app. No helper is needed.

1. Open Nexus at least once, so macOS registers its Safari extension.
2. If your copy of Nexus isn't notarized (an *ad-hoc* build, which Gatekeeper asked you to confirm when you first opened it), first allow unsigned extensions:
   1. In Safari, open **Safari → Settings → Advanced** and turn on **Show features for web developers**.
   2. Choose **Develop → Allow Unsigned Extensions** and confirm with your password.

   Safari turns this off again every time it quits, so repeat it after each Safari restart for ad-hoc builds.
3. In Tools → Browser Integration, click **Set Up** next to Safari (or open **Safari → Settings → Extensions** yourself) and turn on **Nexus Download Manager**.
4. If Safari asks for permission to use the extension on websites, allow it on the sites where you want to use Nexus.

Safari doesn't let extensions take over downloads. Use the right-click menu, the toolbar popup or the button on videos instead.

## Using the extension

### Downloads you start in the browser (Chromium and Firefox)

When you start a download in the browser and it matches your Nexus settings, Nexus takes it over and the browser's own download is cancelled. Then:

- **With the download pop-up on** (the default), a **Download File Info** window appears in front of all apps, even when Nexus has no open window. It shows the file name, size and resumability (Nexus checks the server right away), and lets you change the name, folder, category and queue. Click **Download** to start now, turn off starting now to just **Add** it, or **Cancel**. The browser's download has already been cancelled at this point, so if you cancel here, the file isn't downloaded at all.
- **With the pop-up off** (Settings → Browser → *Show the download dialog for browser downloads*), the download is added and started immediately.
- Streams (HLS `.m3u8`, DASH `.mpd`) always open the media window instead, where you choose the quality.

Capture can be turned off in two places:

- in the extension popup (*Capture downloads*), for that browser only
- in Nexus → Settings → Browser (*Take over downloads from browsers*)

**Filters** are in Nexus → Settings → Browser: file types to capture (empty = every type), file types never to capture, domains never to capture (subdomains included), and a minimum size. A domain filter also applies when the file comes from another server but the page is on that domain. Downloads from private or incognito windows are never captured automatically.

### Right-click menu and popup

- *Download with Nexus* sends a link, image, video, audio or page.
- *Download all links with Nexus* collects downloadable-looking links on the page (up to 1,000).
- The popup has *Send this page to Nexus*, *Download all links*, *Open Nexus*, the list of media found on the page, and switches for capture and for the video/audio button.

These requests go to Nexus even when automatic capture is off, as long as that browser's switch in Tools → Browser Integration is on. They use the same pop-ups as captured downloads.

### Download button on videos and audio

When you point at a video on a page (at least 200 × 112 points and visible), or a video starts playing, a **Download this video** button appears at its top-right corner. Audio players (at least 160 × 24 points) get a **Download this audio** button just above them. Audio that plays without a visible player gets a button docked to the bottom-right corner of the window while it plays. The button fades after a short pause and also works in full screen. Press Escape to hide it.

Clicking the button opens a small list of the media Nexus found on that tab (streams first, up to 20 items), plus the element's own address when it's a plain web address. Choosing an item opens Nexus's media window, where you pick the quality and start the download. **Nothing is downloaded until you click.**

The button needs *Detect videos and audio on web pages* to be on in Nexus → Settings → Browser. You can hide it with *Download button on videos & audio* in the extension popup.

Streams assembled by page scripts (`blob:` addresses) can't be downloaded, and DRM-protected or encrypted streams are refused on purpose.

### Signed-in downloads (Chromium and Firefox)

Some sites only serve a file to signed-in users. Click **Allow** in the popup or on the extension's options page to let the extension forward that site's cookies with the download. The browser asks you to confirm.

Cookies are sent only to Nexus, only with that one download, and Nexus stores them only in your Keychain. You can switch this off again with the same button, or in Nexus with *Accept cookies from the extension*.

### Links that open Nexus (`nexusdm://`)

Safari, other apps and web pages can hand a download to Nexus with a `nexusdm://add?url=…` link. Because any page or app can open such a link, Nexus **always** shows the download pop-up (or the media window for streams) for a single link and waits for you to confirm. A link with several addresses, which is what Safari's *Download all links* sends, is added to the queue directly without a pop-up.

## Troubleshooting

| Problem | What to try |
|---|---|
| The popup says it can't reach Nexus | Make sure Nexus is running. Then click *Set Up* next to the browser in Tools → Browser Integration, or *Install Host* on the family card. If you moved or replaced the app, open it once: it re-registers the helper at launch (unless automatic connection is off in Settings → Browser). |
| A browser is missing from "Browsers on This Mac" | Only installed browsers (and Chromium or Firefox browsers with existing data) from the list above are shown. Click *Refresh* after installing a browser. |
| Chromium browser connects, but nothing happens | Make sure you loaded the bundled `chrome` folder unchanged. Its ID must be `nmnhkajmgppenbhgoeaggdecmedfajkg` (shown on the extensions page). |
| Firefox: the extension disappeared | Temporary add-ons are removed when Firefox quits. Load `manifest.json` again from `about:debugging`. |
| Safari: Nexus isn't in the Extensions list | Open Nexus once from Applications, then reopen Safari Settings. For ad-hoc builds, turn on *Develop → Allow Unsigned Extensions* again (Safari resets it on quit). |
| Downloads aren't taken over | Check the popup's *Capture downloads* switch, Nexus → Settings → Browser (capture switch, file types, excluded domains, minimum size), and that browser's switch in Tools → Browser Integration. Private windows, `blob:` and `data:` downloads are never captured. Nexus must answer within 5 seconds, otherwise the browser keeps the download. |
| No download pop-up appears | It's turned off in Settings → Browser (*Show the download dialog for browser downloads*), so downloads are added directly. |
| No button on videos | Turn on *Detect videos and audio on web pages* in Settings → Browser and *Download button on videos & audio* in the popup. Small or off-screen videos don't get a button. Reload the page after installing the extension. |
| A file that needs a login fails in Nexus | Allow cookie forwarding in the extension and keep *Accept cookies from the extension* on. Safari can't forward cookies, so download such files with Safari itself. |
| A video can't be downloaded | Pages that play a protected or script-assembled stream only allow direct media addresses. Encrypted or DRM-protected streams are refused. |

Diagnostics for developers or support:

```bash
log stream --predicate 'subsystem == "com.nexusdm.NexusDownloadManager" AND category == "browser"' --level debug
```

## Removing the extensions

- Remove the extension in the browser (its extensions page → Remove, or restart Firefox).
- To stop Nexus from registering the helper again, turn off *Connect to installed browsers automatically* in Settings → Browser, or switch that browser off in Tools → Browser Integration. Then click **Uninstall Host**, which deletes the helper files listed below.
- Turn the Safari extension off in Safari → Settings → Extensions. It's removed together with the app.

---

# Part 2 — Technical reference

Sources:

- `Sources/NexusBrowserBridge`: protocol, validation, IPC, policy, `Installer/` (`BrowserCatalog`, `NativeHostManifestInstaller`, `BrowserLauncher`, `ChromeExtensionIdentity`), `Integration/` (`BrowserIntegrationManager`, `CapturePolicy`, `BrowserRequestRouting`), the URL scheme
- `Sources/NexusNativeHost/main.swift` (`nexus-native-host`)
- `Sources/NexusDownloadManager/DependencyContainer.swift` (`BrowserRequestRouter`, `BrowserPromptSink`)
- `Sources/NexusUI/App/DownloadPromptPresenter.swift` (pop-up panels)
- `BrowserExtensions/`: `shared/` code, `chrome/`, `firefox/` and `safari/` manifests and entry points, `safari/Handler/SafariWebExtensionHandler.swift`, `build-extensions.sh`, `tests/`

## Architecture

```
Chromium / Firefox extension
  │ runtime.sendNativeMessage("com.nexusdm.native_host", JSON)
  ▼
nexus-native-host  (Contents/MacOS, started by the browser; stdio, 4-byte LE length + JSON)
  │ same framing, one request per connection
  ▼
Unix socket ~/Library/Application Support/NexusDownloadManager/IPC/nexus.sock  (0600, dir 0700, peer uid checked)
  ▼
IPCServer → BrowserIntegrationManager → BrowserMessageValidator → CapturePolicy
  → BrowserRequestRouter (BrowserRequestRouting) → pop-up (NSPanel) or DownloadManager.add

Safari extension
  │ browser.runtime.sendNativeMessage(...)
  ▼
NexusSafariExtension.appex (sandboxed, SafariWebExtensionHandler)
  │ NSWorkspace.open("nexusdm://add?url=…")
  ▼
App URL handler → BrowserIntegrationManager.handle(urlSchemeRequest:) → CapturePolicy → BrowserRequestRouter
```

There is no TCP or HTTP listener. The sandboxed Safari extension can't reach the socket, so it uses the URL scheme. That also means **no cookies or headers** ever travel the Safari path.

`build-extensions.sh` assembles `BrowserExtensions/dist/{chrome,firefox,safari}` from `shared/` plus each browser's `manifest.json` and `background.js`. `--check` also runs `node --check` on every script and checks that the files each manifest references exist. `scripts/build-app.sh` copies `dist/*` into `Contents/Resources/BrowserExtensions/`, and the Safari resources into the appex.

## Native host

`nexus-native-host` (`NativeHostRelay`) reads framed messages from stdin, forwards each one to the app over the socket, and writes the framed response to stdout. Nothing else is written to stdout; diagnostics go to `os_log`. `SIGPIPE` is ignored.

**Launching the app.** If the socket isn't reachable, the host starts the app with `/usr/bin/open -g -b com.nexusdm.NexusDownloadManager`, but **only** for user-initiated requests: `openApp`, `downloadBatch`, and `download` with `explicit: true`. Pings, config polls, media reports and automatic captures never start the app. It waits up to 15 s for the socket (connect timeout 2 s, response timeout 30 s).

**When the app is unreachable**, the host answers `rejected` / `app-unavailable`, and the extension leaves the download to the browser. An invalid input frame (for example oversized) makes the host exit with status 1 without writing anything else.

Environment variables for development: `NEXUS_IPC_SOCKET` (socket path override) and `NEXUS_IPC_NO_LAUNCH=1` (never launch the app).

## Browser catalog and host manifests

`BrowserCatalog.entries` lists every supported browser with its bundle id, family, user-data directory (relative to `~/Library/Application Support/`) and extensions page:

| Browser | Bundle id | Data directory | Extensions page |
|---|---|---|---|
| Google Chrome | `com.google.Chrome` | `Google/Chrome` | `chrome://extensions` |
| Chrome Beta / Dev / Canary | `com.google.Chrome.beta` / `.dev` / `.canary` | `Google/Chrome Beta` / `Google/Chrome Dev` / `Google/Chrome Canary` | `chrome://extensions` |
| Chromium | `org.chromium.Chromium` | `Chromium` | `chrome://extensions` |
| Microsoft Edge (+ Beta, Dev, Canary) | `com.microsoft.edgemac` (`.Beta`, `.Dev`, `.Canary`) | `Microsoft Edge` (`… Beta`, `… Dev`, `… Canary`) | `edge://extensions` |
| Brave (+ Beta, Nightly) | `com.brave.Browser` (`.beta`, `.nightly`) | `BraveSoftware/Brave-Browser` (`-Beta`, `-Nightly`) | `brave://extensions` |
| Vivaldi / Vivaldi Snapshot | `com.vivaldi.Vivaldi` / `.snapshot` | `Vivaldi` / `Vivaldi Snapshot` | `vivaldi://extensions` |
| Opera / Opera GX / Opera Beta / Opera Developer | `com.operasoftware.Opera` / `.OperaGX` / `.OperaNext` / `.OperaDeveloper` | same as the bundle id | `opera://extensions` |
| Arc | `company.thebrowser.Browser` | `Arc/User Data` | `arc://extensions` |
| Yandex Browser | `ru.yandex.desktop.yandex-browser` | `Yandex/YandexBrowser` | `browser://extensions` |
| Firefox, Developer Edition, Nightly | `org.mozilla.firefox`, `.firefoxdeveloperedition`, `.nightly` | `Mozilla` (shared) | `about:debugging#/runtime/this-firefox` |
| LibreWolf | `io.gitlab.librewolf-community` | `LibreWolf` | `about:debugging#/runtime/this-firefox` |
| Safari | `com.apple.Safari` | — | — |

`NativeHostManifestInstaller.install(for:)` writes `com.nexusdm.native_host.json` (mode `0644`, replacing a symlink at that path) into `<data directory>/NativeMessagingHosts/`:

- **Google Chrome** and **Firefox** always get a manifest.
- Every other catalog browser of that family gets one only when its app is installed (located with `NSWorkspace.urlForApplication(withBundleIdentifier:)`) or its data directory already exists.
- Chromium-family manifests contain `allowed_origins: ["chrome-extension://nmnhkajmgppenbhgoeaggdecmedfajkg/"]`. Firefox-family manifests contain `allowed_extensions: ["nexus-download-manager@nexusdm.app"]`.
- Each manifest has `"type": "stdio"` and `"path"` set to the absolute path of `Contents/MacOS/nexus-native-host` in the running app. A manifest counts as installed only when it names this host **and** points at the current app's helper.
- `uninstall(for:)` removes the manifest from every catalog directory of the family. For Chrome, it also removes manifests from the discovered Chromium profiles (next section).

UC Browser has no catalog entry, because no current macOS version is known. A Chromium-based install would be found by discovery.

### Discovered Chromium browsers

`ChromiumProfileScanner.scan` walks up to 3 directory levels below `~/Library/Application Support`, skipping hidden folders and symlinks. It matches a folder that contains both a `Local State` file and `Default/Preferences`, and doesn't descend further into a match.

The scan skips:
- folders already in the catalog
- Nexus's own `NexusDownloadManager` folder

Electron apps that keep `Preferences` at the root of their folder don't match. Apps that embed a full Chromium browser profile can.

Each match is listed as "*first folder name other than `User Data`* (Chromium-based)", with id `chromium-dir:<relative path>`.

Discovered browsers are connected **only** by an explicit Set Up. `setUpBrowser(id:)` calls `NativeHostManifestInstaller.installDiscovered(relativePath:)`. That function:
- requires the path to resolve inside Application Support (`PathSafety.ensure`)
- checks again that it's a Chromium profile
- writes the Chrome manifest to `<path>/NativeMessagingHosts/`

It doesn't open an extensions page. `manifestURLs(for:)`, and therefore `install(for:)` and auto-integration, never write into discovered folders.

The Chrome extension ID is fixed by the public key in `chrome/manifest.json` (`"key"`). `ChromeExtensionIdentity.extensionID` is derived from it: the first 128 bits of SHA-256 over the DER key, written with the letters a–p.

### Automatic integration

`BrowserIntegrationManager.start()` calls `autoIntegrateIfEnabled()`. It does nothing when `settings.browser.autoIntegrateBrowsers` is off (default **on**) or when the bundled `nexus-native-host` isn't executable (for example `swift run` outside a bundle). Otherwise it runs `install(for:)` for Chrome and Firefox, skipping any family whose switch in Tools → Browser Integration is off. It runs at every launch, so manifests follow the app when it moves. Failures are logged and don't stop the app.

### Detected browsers and Set Up

- `detectedBrowsers()` returns, each with its host-registration status:
  - the catalog entries whose app is installed
  - non-Safari catalog entries whose data directory exists
  - the discovered Chromium browsers

  These back the *Browsers on This Mac* list.
- `setUpBrowser(id:)`:
  - Chromium or Firefox: installs the host for the family, then opens the entry's extensions page in that browser (`NSWorkspace.open(_:withApplicationAt:)`, via `BrowserLauncher`). It throws `notFound` if the browser app isn't installed. The view model also reveals the bundled extension folder.
  - Safari: calls `SFSafariApplication.showPreferencesForExtension(withIdentifier: "com.nexusdm.NexusDownloadManager.SafariExtension")`.
- Loading the unpacked or temporary extension is still a manual step, because browsers don't allow apps to install unpacked extensions.

## Message protocol (version 1)

Every message is a JSON object with `"v": 1`, `"type"`, `"browser"` (`chrome`, `firefox` or `safari`), an optional `"extensionVersion"` and an optional `"requestId"`, which is echoed back. All Chromium browsers identify as `chrome`, and all Firefox browsers as `firefox`.

| Request `type` | Payload | Response |
|---|---|---|
| `ping` | — | `pong` with `appVersion` |
| `getConfig` | — | `config`: `enabled`, `captureEnabled`, `capturedExtensions`, `excludedDomains`, `excludedExtensions`, `minimumCaptureSize`, `detectMedia`, `acceptCookies` |
| `download` | `url`, `referrer`, `pageURL`, `filename`, `mimeType`, `fileSize`, `headers`, `cookies`, `incognito`, `explicit` | `accepted` (`downloadIDs`) or `rejected` |
| `downloadBatch` | `urls`, `referrer`, `pageURL`, `incognito` | `accepted` or `rejected` |
| `media` | `pageURL`, `pageTitle`, `candidates[{url, mime, size}]` | `accepted` (stored in the app's detected-media list) or `rejected` |
| `openApp` | — | `accepted` |

Response types: `pong`, `config`, `accepted`, `rejected`, `error`. Rejection reasons: `disabled`, `excluded`, `invalid`, `error`, `app-unavailable`.

When a request is routed to a pop-up, the app answers `accepted` with a placeholder id. The real download is created only when the user confirms.

### Validation limits

`BrowserProtocolLimits`. The app validates everything again, whatever the extension already checked.

| Item | Limit |
|---|---|
| Framed message (native messaging and IPC) | 1 MiB; oversized frames are rejected from the header alone, before buffering the payload |
| URL | 16 KiB UTF-8, absolute `http`, `https` or `ftp`, no control characters |
| `cookies` | 8 KiB, no control characters |
| Suggested file name | 1024 bytes before sanitizing; then `FilenameSanitizer` |
| MIME type | 255 bytes, `type/subtype` |
| Headers | at most 8, values ≤ 2048 bytes; **only** `User-Agent`, `Referer`, `Accept-Language`. Any other header is rejected, `Authorization` and `Cookie` included. |
| Batch | 1000 URLs; invalid and duplicate URLs are dropped |
| Media report | 100 candidates |
| Page title | 1024 bytes |
| `requestId` | 64 bytes |
| `extensionVersion` | 32 bytes |
| Reported file size | ≤ 1 PiB |

Unknown types, unsupported versions and unknown browsers are rejected as `invalid`. Malformed JSON produces a `rejected`/`invalid` response; the server doesn't crash or close silently.

### IPC server hardening

`IPCServer` and `IPCListener`:

- The socket directory is created and reset to `0700`. The socket file is `chmod 0600`.
- A stale socket file is removed at start, but a live one (another app instance) is not taken over. Socket paths longer than `sun_path` are refused.
- Every connection's peer uid is checked with `getpeereid` and must equal the app's uid. Other users are dropped.
- At most 16 concurrent connections. Read timeout 10 s (also the idle timeout), write timeout 5 s, handler timeout 60 s, at most 1000 messages per connection.
- Blocking I/O runs on dedicated threads, not the Swift concurrency pool.

## Capture policy

The extension pre-filters with `shared/policy.js` to avoid needless round trips. The app decides with `CapturePolicy` (`Sources/NexusBrowserBridge/Integration/CapturePolicy.swift`), which implements the same rules:

1. The browser family's switch (`browser_integrations.is_enabled`, on by default) must be on, or **every** request is rejected (`disabled`), explicit ones included.
2. **Automatic** captures (`explicit: false`) also require:
   - `browser.captureEnabled` (default on)
   - a non-private window
   - none of the download URL, page URL or referrer hosts in `excludedDomains` (subdomains match)
   - an extension (from the file name first, else the URL path) not in `excludedExtensions`
   - when `capturedExtensions` is non-empty, an extension in that list. The default list: zip, rar, 7z, tar, gz, bz2, xz, dmg, pkg, iso, exe, msi, apk, mp4, mkv, avi, mov, webm, mp3, flac, wav, m4a, aac, ogg, pdf, epub, doc, docx, xls, xlsx, ppt, pptx, torrent.
   - a known size of at least `minimumCaptureSize` (default 0). Unknown sizes pass.
3. **Explicit** requests (context menu, popup, media list, in-page button, Safari, `nexusdm://`) skip the filters in step 2, because the user asked for that download.
4. Cookies are removed unless `browser.acceptCookies` is on (default on).

In the extension (`background-core.js`, `onDownloadCreated`):

- Only `in_progress` downloads not started by an extension are considered, and only `http(s)` URLs (never `blob:`, `data:`, `file:`).
- The popup toggle must be on.
- Until the app has answered `getConfig`, the default config keeps capture off. The config is cached in `storage.local` and refreshed every 60 s (`alarms`).
- Automatic requests time out after 5 s, explicit ones after 20 s.
- **Only after the app answers `accepted`** does the extension call `downloads.cancel` and `downloads.erase` on the browser's download. On rejection, error or timeout the browser keeps downloading. The bytes the browser received before the hand-off are discarded.

## Routing accepted requests

`BrowserRequestRouting.decide` (pure, unit tested) runs on every accepted request. `BrowserRequestRouter.route` in `DependencyContainer.swift` applies the decision. The media kind comes from `MediaDetector.classify(url:mimeType:)`.

| Request | UI attached | Headless (no UI, for example the smoke test) |
|---|---|---|
| HLS or DASH stream | media pop-up (quality and rendition list) | added directly |
| Media picked by the user (`explicit` with a media kind, from native messaging, e.g. the in-page button or popup media list) | media pop-up | added directly |
| `nexusdm://` URL-scheme request (not a stream) | **always** the download pop-up | **rejected** ("confirmation required") |
| Any other request, `browser.showDownloadPrompt` on (default) | "Download File Info" pop-up | added directly |
| Any other request, `showDownloadPrompt` off | added and started immediately | added directly |

**Direct adds** become `NewDownloadRequest`s with `source = browser`, `startImmediately = true` and `allowDuplicate = true`. The referrer is the request's referrer, else the page URL. The forwarded `User-Agent` becomes the download's user agent. Batches are added directly with `DownloadManager.addBatch`, without a pop-up.

**Pop-ups.** `BrowserPromptSink` hands requests from the background context to the UI once `AppModel` exists (`main.swift` attaches the handlers). `DownloadPromptPresenter` shows each prompt as a floating `NSPanel`:

- titled "Download File Info" or "Download Media"
- level `.floating`, shown even when Nexus has no open window; Nexus activates
- several prompts cascade
- the content is the regular Add Download or Media sheet, prefilled and probed on open (size, resumability)

The download form carries the browser's headers and cookies into the engine request, so cookies end up in the Keychain as usual. Closing the panel with Cancel creates nothing. The browser's own download has already been cancelled by then.

## Cookies

- Only the Chromium and Firefox extensions forward cookies. They need the **optional** `cookies` permission plus host access for `http://*/*` and `https://*/*`, which the user grants with the *Allow* button in the popup or options page (`permissions.request` inside the click handler).
- Before each request the extension checks `permissions.contains` for the download's origin and that the app's config has `acceptCookies`. Then it sends `cookies.getAll({url})` as a single `Cookie` header value in the dedicated `cookies` field, never as a header.
- The app stores the value in the Keychain (`com.nexusdm.NexusDownloadManager.cookies`, account = download id) via `CookieManager`. SQLite only records `has_cookies`. The secret is deleted when the download is removed.
- **Never through the URL scheme.** `NexusURLSchemeCodec` never encodes cookies or headers and ignores any cookie parameter when decoding, because URLs can be logged, shared and opened by any page.
- **Never from a private window.** `cookies.getAll({url})` without a cookie store reads the normal profile's cookies, which don't belong to a private window, and a private session's own cookies must not outlive the window in the Keychain. So requests from private or incognito windows carry no cookies at all (`cookiesFor` in `background-core.js`). They are still marked `incognito`, and the app never uses a browser session for a site video from one.

## Site video pages

On YouTube, Dailymotion, Facebook, Instagram, X and LinkedIn, the popup and the in-page panel offer **Download this video**, which sends the video's own page to Nexus. Nexus then opens its quality picker. `siteVideoMatch` in `shared/policy.js` follows the app's `SitePageClassifier` rule for rule:
- exact hosts;
- known video paths with well-formed IDs;
- the same canonical address.

A page the app would refuse never gets the button, because it would only become a download of the site's HTML. Examples are an X post's Likes or Quotes list, an Instagram audio page and a channel. `BrowserExtensions/tests/site-video-urls.json` is checked by both test suites, so the two can't drift apart.

Which address is sent:
- For the page's main player on YouTube or Dailymotion, the page itself, whatever end-screen links sit in the player.
- In a feed, the post's own permalink found near the player.
- For a link to the page's own post, the page's address, which keeps X's `/video/<n>`.

When the site moves to another video in place, the open panel closes and the main player gets its button again. A stale Open Graph title from the first video is ignored. If the browser can't start Nexus's helper (`host-missing`), the popup says Nexus isn't set up for this browser rather than "not running".

## Media detection

Content scripts run on all http/https pages at `document_idle`, in this order: `policy.js`, `content-media.js`, `content-overlay.js`.

- **`content-media.js`** scans `<video>`, `<audio>` and `<source>` elements, rescanning on DOM changes and media events (throttled to 1.5 s, at most 50 candidates). `blob:` and `mediasource:` sources are only noted as "stream present". It also answers *collect links* requests for *Download all links* (up to 2000 anchors). It never downloads anything.
- **Network observation** (Chromium and Firefox). `webRequest.onHeadersReceived` reads `Content-Type` and `Content-Length` of `media`, `xmlhttprequest` and `other` requests. It's observational only, never blocking. Browsers deliver these events only for sites the extension has host access to, and the manifests request host access only as an optional permission. Without it, detection relies on the content script.
- **Classification** (`policy.js` `mediaKind`): HLS (`mpegurl` MIME or `.m3u8`), DASH (`application/dash+xml` or `.mpd`), and direct audio and video by MIME or extension.
- Up to 50 items per tab, cleared on navigation and when the tab closes. The tab's badge shows the count.
- Chromium and Firefox report candidates to the app 2 s after the last change (`media` message), when `detectMedia` is on. The app keeps the most recent 200. Safari lists them in the popup only.
- Downloading a candidate goes through the app's media pipeline. Encrypted HLS and DASH with `ContentProtection` are refused (see [DOWNLOAD_ENGINE.md](DOWNLOAD_ENGINE.md#hls-and-dash)).

### In-page button (`content-overlay.js`)

Enabled only when the app's config has `detectMedia` and the extension preference `nexusShowOverlay` isn't `false` (default true; popup toggle *Download button on videos & audio*, background command `nexus:setShowOverlay`).

| Trigger | Button |
|---|---|
| Pointer over a visible `<video>` of at least 200 × 112 | "Download this video", inside the top-right corner |
| Pointer over a visible `<audio>` of at least 160 × 24 | "Download this audio", 38 px above the player |
| A `play` event on an eligible element | same as above |
| A `play` event on audio without an eligible visible player | docked to the bottom-right of the viewport while it plays; hidden on `ended` |

Anchored buttons hide 1.8 s after the pointer leaves, unless the panel is open. Escape hides the button. It follows scrolling and resizing, and is re-parented into the fullscreen element in full screen.

The panel asks the background for the tab's detected media (`nexus:getMedia`, which uses the sender's tab). `overlayItems` sorts it HLS, DASH, video, then audio (audio first for audio targets), larger files first, at most 20 entries, and adds the element's own `http(s)` source if it isn't listed yet.

Choosing an item sends `nexus:downloadMedia`. The background accepts a URL that isn't in the tab's list only when it's flagged as the element's direct source, comes from a content script in a tab, and is an `http(s)` URL. It then sends an **explicit** `download` request with the tab's URL as referrer and page.

The UI lives in a **closed shadow root** in a zero-size fixed host element (z-index max), so page styles can't change it and page scripts can't reach into it. It never starts a download without a click.

## Safari specifics

- The extension is `NexusSafariExtension.appex` (bundle id `com.nexusdm.NexusDownloadManager.SafariExtension`), sandboxed (`com.apple.security.app-sandbox`) and built by `scripts/build-app.sh` (see `BrowserExtensions/safari/BUILD.txt`).
- `SafariWebExtensionHandler` validates every message (protocol version, URL ≤ 16 KiB and http/https/ftp, batch ≤ 1000) and opens:
  - `nexusdm://add?url=…&referrer=…&page=…&filename=…&mime=…&size=…&browser=safari` for one download
  - several `url=` parameters for batches, split into links of at most 50 URLs and 32 KiB
  - `nexusdm://open`
- Its `getConfig` answer is static: capture off, media detection on (so the in-page button works), cookies off. Safari has no download takeover, cookie access or `webRequest`.
- The app decodes `nexusdm://` with `NexusURLSchemeCodec`: at most 64 KiB and 200 `url` parameters, file names sanitized. Requests are always `explicit`, with origin `urlScheme`. A link without `browser=` counts as Safari.
- Because of the routing rules above, a single `nexusdm://add` request always needs confirmation in a pop-up, and is rejected when no UI is attached. Multi-URL links (`addBatch`) from the URL scheme open the **Download Links** pop-up (the batch list) for confirmation, and are refused when headless. Batches from the native messaging host (the Chrome/Firefox context menu "Download all links") are added directly, because the user chose them in the browser.

## Extension permissions

| Permission | Chromium | Firefox | Safari | Why |
|---|---|---|---|---|
| `nativeMessaging` | ✓ | ✓ | ✓ | talk to `nexus-native-host` (Safari: to the bundled handler) |
| `downloads` | ✓ | ✓ | — | see new downloads, and cancel or erase them after Nexus accepted |
| `contextMenus` / `menus` | ✓ | ✓ (`menus`) | ✓ | *Download with Nexus*, *Download all links with Nexus* |
| `storage` | ✓ | ✓ | ✓ | popup preferences (capture switch, badge, in-page button) and the cached app config |
| `alarms` | ✓ | ✓ | — | refresh the app config every minute |
| `webRequest` | ✓ | ✓ | — | read response headers to detect media (observe only) |
| `activeTab` | ✓ | ✓ | ✓ | act on the current tab from the popup (send page, collect links) |
| `cookies` (optional) | ✓ | ✓ | — | forward cookies, only after the user clicks *Allow* |
| host `http://*/*`, `https://*/*` (optional) | ✓ | ✓ | — | requested together with `cookies`; needed to read cookies and receive `webRequest` events |
| content scripts on http/https pages (`policy.js`, `content-media.js`, `content-overlay.js`) | ✓ | ✓ | ✓ | media element scan, link collection and the in-page button |

The extensions make no network requests of their own, and their only messaging target is Nexus.

## Tests

- Swift: `swift test --filter NexusBrowserBridgeTests`, 71 tests. Covered:
  - framing, validation and the header allow-list
  - capture policy and the URL scheme codec
  - IPC (permissions, uid check, limits)
  - the manifest installer (temporary home directory)
  - the browser catalog, Chromium profile discovery, auto-integration (installed browsers only, the setting and a missing host executable) and Set Up with a fake launcher
  - request routing (`AutoIntegrationTests.swift`)
  - end-to-end `nexus-native-host` → IPC → manager
- The pop-up panels and the prefilled form are tested in `NexusUITests` (`DownloadPromptTests.swift`).
- JavaScript: `node --test BrowserExtensions/tests/` (Node 20+), 24 tests of `policy.js` (including the overlay helpers, also for audio) and `protocol.js`.
- No test touches real browser profiles, launches a browser, or uses the app's real socket; the tests use temporary socket paths and homes.
