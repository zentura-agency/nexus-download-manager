# Security

This document summarizes the threat model and the security controls that are actually implemented in Nexus Download Manager, with pointers to the code. Where a control is missing, it's listed as a limitation.

## Threat model summary

Nexus is a single-user desktop app. It runs as the logged-in user, without a privileged helper or daemon (ARCHITECTURE ADR-8). It processes a lot of untrusted input:

| Untrusted source | Examples | Main risks |
|---|---|---|
| Remote servers | HTTP/FTP responses, headers, redirects, file names, HLS/DASH manifests | path traversal through names, credential leaks on redirect, corrupt or mixed files, resource exhaustion |
| BitTorrent | .torrent files, magnet links, peers, trackers, metadata from the swarm | path traversal, parser bombs, private-torrent leaks |
| Browser extensions and other local processes | native messaging frames, `nexusdm://` URLs | injection, oversized input, cookie theft, other local users |
| Archives | ZIP files the user extracts | traversal, symlink escapes, zip bombs |
| The local disk | symlinks planted in download or data folders | overwriting files outside the intended directory |

Out of scope: an attacker who already runs code as the same user (they can read the Keychain items Nexus can read, and the data folder), and malware inside downloaded files. Nexus never runs downloads, but it doesn't scan them either.

## No server, no telemetry

- No account, cloud service, remote database or analytics. The database is a local SQLite file (see [DATABASE.md](DATABASE.md)).
- No crash reporting or telemetry code. Logs go only to the local unified log (`os.Logger`, subsystem `com.nexusdm.NexusDownloadManager`).

### Outbound connections

| Connection | When |
|---|---|
| Download servers (HTTP/HTTPS/FTP), including probes (`HEAD` and `Range: bytes=0-0`) and HLS/DASH manifests and segments | only for URLs the user adds, or that the user sends from a browser, or that the browser was already downloading |
| BitTorrent peers and trackers | only for torrents the user adds |
| BitTorrent DHT | **On by default.** The libtorrent session starts at launch and bootstraps from `dht.libtorrent.org`, `router.bittorrent.com`, `router.utorrent.com` and `dht.transmissionbt.com` even when no torrents exist. Turn DHT off in Settings → BitTorrent to prevent this. |
| LSD (local multicast) | on by default, LAN only |
| UPnP / NAT-PMP (router port mapping) | off by default |
| Sparkle update checks | **On by default** in release builds (decision of 2026-11-29). About once a day Sparkle reads `https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/appcast.xml` (`scripts/release.config`). An update is installed only after its Ed25519 signature verifies against the public key in the app. Turn checks off in Settings → Privacy (`privacy.checkForUpdates`); then no update traffic happens. Builds without a feed URL and key never check. |
| Site video tools | when the user installs site video support: the GitHub API and release assets of yt-dlp and Deno, and ffmpeg.martin-riedl.de, each checksum-verified (see [SITE_VIDEO_DESIGN.md](SITE_VIDEO_DESIGN.md)) |
| Site engine | the video, playlist or other page the user explicitly opens in the picker (yt-dlp reads it; never with a browser session for sites other than YouTube, Dailymotion, Facebook, Instagram, X and LinkedIn, and for those only when the user allows it) |
| Folder pages | the page the user asks Batch Download to list file links from (its own ephemeral session: no cookies, no cache, at most 8 MiB) |

### Inbound listeners

| Listener | Exposure |
|---|---|
| libtorrent | listens on `0.0.0.0` and `[::]` on a random port chosen at first launch (49152–65000) for incoming peer connections, TCP and uTP |
| Browser integration | a Unix domain socket only, no TCP or HTTP listener |

## Secrets in the Keychain

Code: `Sources/NexusNetworking/Security/`.

| Secret | Keychain service | Account |
|---|---|---|
| HTTP/FTP credentials of a download (JSON `{user, password}`) | `com.nexusdm.NexusDownloadManager.credentials` | download UUID |
| Cookies of a download (`Cookie` header value) | `com.nexusdm.NexusDownloadManager.cookies` | download UUID |
| Proxy password | `com.nexusdm.NexusDownloadManager.proxy` | `proxy` |

- Generic-password items with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, so they're never synced to iCloud or migrated to another device.
- Credentials typed into a URL (`https://user:pass@host/…`) are removed from the URL before it's stored (`URLValidator.extractCredentials`) and go to the Keychain.
- SQLite only stores `has_credentials` / `has_cookies` flags. `GRDBDownloadRepository.replaceHeaders` drops `Authorization`, `Cookie`, `Proxy-Authorization` and `Set-Cookie`.
- Secrets are deleted when the download is removed, and also when adding it fails with a non-retryable error.
- URLSession runs with an ephemeral configuration: no cookie storage, no credential storage, no URL cache. Cookies and credentials are attached explicitly per request. Challenge credentials use `persistence: .none` and are offered only to the original host.
- Logging: URLs are logged through `URLValidator.redacted` (query and credentials removed), with `privacy: .private`. Credentials and cookies are never logged. Tracker logs include the host only, not the announce path (private-tracker passkeys).
- Tests use an in-memory store or a unique Keychain service prefix, so they never touch real items.

## URL and redirect validation

- `URLValidator` (`Sources/NexusCore/Utilities/URLValidator.swift`):
  - Download schemes are limited to `http`, `https` and `ftp`. `file:`, `javascript:`, `data:` and others are rejected, and `magnet:` goes to the torrent path.
  - A host is required. It may be at most 253 characters, using letters, digits, `-`, `.` or `_` (or an IPv6 literal), with no leading dot and no `..`.
  - Ports must be 1–65535. Typed input is limited to 32 KiB without control characters.
- `HTTPRedirectPolicy` (`Sources/NexusNetworking/HTTP/HTTPRedirectPolicy.swift`):
  - At most 10 hops (`tooManyRedirects`).
  - Each hop must target http or https with a host.
  - **HTTPS → HTTP downgrades are blocked** (`insecureRedirect`) unless the user enables *allow insecure redirects* (`downloads.allowInsecureRedirects`, default off).
  - **`Authorization` and `Cookie` are stripped** whenever the redirect target's host differs from the original request's host, and on any https → http hop (when allowed). For same-host hops they're restored, because URLSession drops `Authorization` on redirects.
- `HTTPHeaderManager` rejects header names or values that contain CR, LF or NUL (header injection). It drops hop-by-hop, transport-owned and conditional headers, always requests `identity` encoding, and never sends non-HTTP referrers.
- Media manifests: every segment and manifest URL must be http or https and pass `URLValidator`. Manifests are capped at 5 MiB, 50,000 segments, 1,000 variants and 500,000 XML elements.

Limitations:

- Private, link-local and loopback addresses are **not** blocked. Any valid host the user adds is fetched, including addresses on the local network.
- Credentials attached to a download are sent preemptively as `Authorization: Basic` to the original host, also over plain `http://` if that's the URL the user gave.
- FTP is plain FTP without TLS, so FTP logins travel unencrypted.

## File name and path safety

- `FilenameSanitizer` (`Sources/NexusCore/Utilities/FilenameSanitizer.swift`) produces a single path component from untrusted names: URLs, `Content-Disposition`, browser file names, torrent names.
  - Everything up to the last `/` or `\` is dropped.
  - `:`, NUL, control characters and bidirectional override or isolate characters (U+202E, U+202D, U+200E, U+200F, U+2066–U+2069) become `_`.
  - Leading dots are removed (no hidden or relative names), as are trailing dots and spaces.
  - Empty results become `download`. The result fits in 255 UTF-8 bytes, keeping the extension.
- `PathSafety` (`Sources/NexusCore/Utilities/PathSafety.swift`):
  - Relative paths from torrents, archives and media are split into components that are each sanitized. Absolute paths, `~`, `..`, NUL, backslash traversal and drive letters are rejected.
  - `resolve`/`ensure` check that the result, after resolving symlinks of the existing ancestors, stays inside the root.
  - Destination directories must be absolute and writable.
- Partial and final files:
  - Partials are opened with `O_NOFOLLOW` and must be regular files, so a symlink planted at `<name>.nexuspart` is refused.
  - A symlink at the destination name counts as taken.
  - Finalizing uses `renamex_np(RENAME_EXCL)`, which never silently replaces an existing file unless the user chose the `overwrite` conflict policy. The default is `rename`.
- Torrent blobs are named only by validated hex info-hashes. Blob paths stored in SQLite must lie inside `Torrents/`.
- ZIP extraction (`Sources/NexusFileSystem/Zip/`):

  | Control | Default |
  |---|---|
  | Entry names | must pass `PathSafety` |
  | Symlink and special-file entries | refused |
  | Encrypted entries | refused |
  | Compression methods | stored and deflate only |
  | Overlapping entries (zip bombs) | refused |
  | Lying sizes and CRC mismatches | rejected, partial output removed |
  | Max entries | 100,000 |
  | Max total uncompressed size | 20 GiB |
  | Max compression ratio per entry | 1000:1 |
  | Max central directory | 512 MiB |
  | Existing symlinks in the destination | never followed (extraction uses `O_NOFOLLOW` directory descriptors) |
  | Permissions | normalized to `0644`/`0755` |

## Downloads are never executed

- No code path runs, mounts or installs a downloaded file. The only process launches in the app are `osascript` for user-scheduled sleep or shutdown, and `/usr/bin/open -g -b <bundle id>` in the native host to start Nexus itself.
- A completed download is opened only when the user chooses *Open*, through `NSWorkspace.open` (Launch Services, with the usual Gatekeeper checks for apps).
- Deleting files prefers the Trash.

**Quarantine.** After a completed HTTP, FTP or HLS/DASH download is moved into place, `QuarantineMarker.mark` (`Sources/NexusFileSystem/QuarantineMarker.swift`) sets `com.apple.quarantine` on it, the way browsers do:

- Value: `0081;<hex unix time>;Nexus Download Manager;<UUID>`, written with `XATTR_NOFOLLOW`.
- An existing quarantine attribute is kept.
- If the filesystem doesn't support extended attributes, a notice is logged and the download still completes.

So Gatekeeper checks downloaded apps, installers and scripts when they're first opened. The single-connection HTTP transfer test asserts the attribute.

Limitation: files downloaded by the **BitTorrent** engine aren't quarantined yet. libtorrent writes them directly, and nothing marks them afterwards.

## Browser integration and IPC hardening

Details are in [BROWSER_INTEGRATION.md](BROWSER_INTEGRATION.md). In short:

- No network listener. The socket is `~/Library/Application Support/NexusDownloadManager/IPC/nexus.sock`, socket mode `0600`, directory `0700`.
- Every connection's peer uid is checked with `getpeereid` and must match the app's uid.
- At most 16 concurrent connections. Read timeout 10 s, write timeout 5 s, handler timeout 60 s, 1000 messages per connection.
- 1 MiB frame limit, enforced from the length header before the payload is buffered.
- Strict validation (`BrowserMessageValidator`, `BrowserProtocolLimits`):
  - protocol version, known types and browsers
  - URLs at most 16 KiB and http, https or ftp only
  - only the `User-Agent`, `Referer` and `Accept-Language` headers are accepted
  - cookies at most 8 KiB, batches at most 1000 URLs, media reports at most 100 candidates
- Native messaging manifests only allow the fixed Chrome extension ID or the Firefox add-on ID.
  - By default (`browser.autoIntegrateBrowsers`), the app writes them at every launch into the `NativeMessagingHosts` directories of Google Chrome, Firefox and every other catalog browser that is installed or has a data directory. This is skipped when the bundled host isn't executable, and for browser families the user switched off.
  - The manifests only let those extensions start the bundled `nexus-native-host`.
- The native host starts the app only for user-initiated requests.
- Cookies are forwarded only after the user grants the optional `cookies` permission, only if the app accepts cookies, and are stored only in the Keychain. Cookies and headers are never carried by `nexusdm://` URLs; cookie parameters are ignored when decoding.
- **Safari sandbox.** The Safari Web Extension's native part is a separate app extension signed with `com.apple.security.app-sandbox` (`BrowserExtensions/safari/Handler/Extension.entitlements`). It can't reach the socket, files or cookies. It validates messages and forwards them only as `nexusdm://` URLs.

- **Confirmation for `nexusdm://`.** Any local app or web page can open a `nexusdm://add?url=…` link. `BrowserRequestRouting` therefore always routes a single URL-scheme request to a pop-up the user must confirm (the download pop-up, or the media pop-up for streams), and rejects it when no UI is attached. Captured browser downloads also open the "Download File Info" pop-up by default (`browser.showDownloadPrompt`).
- **In-page button.** The "Download this video / audio" button (`content-overlay.js`) lives in a closed shadow root. It never downloads without a click. A URL that isn't in the tab's detected list is accepted only as the clicked element's own `http(s)` source.

Multi-link `nexusdm://add` requests (several `url` parameters, the format Safari's *Download all links* uses) open the **Download Links** pop-up, so nothing they contain starts until the user confirms. Without a UI attached, they're refused.

## Media: DRM and encryption refusal

ARCHITECTURE ADR-10. Nexus doesn't bypass access controls:

- HLS: any `EXT-X-KEY` or `EXT-X-SESSION-KEY` with a `METHOD` other than `NONE`, or a FairPlay `skd:` key URI, is rejected with `protectedContent`. This covers AES-128, SAMPLE-AES and SAMPLE-AES-CTR. Keys are never fetched, and the check runs before any segment is downloaded.
- DASH: any `ContentProtection` element anywhere in the MPD is rejected.
- Live streams are rejected.

## BitTorrent input and private torrents

See [BITTORRENT_ENGINE.md](BITTORRENT_ENGINE.md#validation-and-security).

- **`.torrent` files** are validated by a Swift parser before libtorrent sees them: at most 10 MiB, bencode depth at most 64 and at most 4,000,000 tokens, power-of-two piece length of at least 16 KiB, a consistent `pieces` length, and safe paths for every file and symlink. Metadata received for a magnet is validated the same way, and the torrent is removed from the session if it fails.
- **Magnet links** are at most 64 KiB with a strict info-hash format. Invalid trackers are dropped. **Tracker URLs** must be http, https or udp, at most 2048 characters.
- **Private torrents:** adding trackers is refused (both in Swift and in the C bridge), and forced re-announces skip the DHT. libtorrent keeps private torrents off DHT, PEX and LSD.
- **Bridge:** no C++ exception crosses the C ABI. All entry points are wrapped in `try`/`catch`.

## File permissions

- `AppPaths.createDirectories()` creates the data root and `Backups/`, `Torrents/`, `Logs/`, `IPC/` and `Temp/` with mode `0700`, and resets the mode if it's different.
- `database.sqlite` and its `-wal` and `-shm` files are set to `0600`, and so are backups and torrent blobs. Media working directories are `0700`.
- Downloaded files are created with mode `0644` in the user's chosen folder.

## Code signing

Built by `scripts/build-app.sh`. Signing goes inside out: Sparkle's XPC services, Autoupdate and Updater.app, then the framework, then the Safari appex, then `nexus-native-host`, then the app.

- **Hardened Runtime is always on** (`codesign --options runtime`), for ad-hoc and Developer ID builds alike. Developer ID builds also get `--timestamp` and can be notarized (see [BUILD_AND_RELEASE.md](BUILD_AND_RELEASE.md)).
- **Entitlements:**

  | File | Signs | Content |
  |---|---|---|
  | `Resources/NexusDownloadManager.entitlements` | the app | only `com.apple.security.automation.apple-events`, for user-scheduled sleep or shutdown through System Events (macOS asks for consent). The main app is **not sandboxed**. |
  | `Resources/NativeHost.entitlements` | `nexus-native-host` | no exceptions |
  | `BrowserExtensions/safari/Handler/Extension.entitlements` | the Safari appex | `com.apple.security.app-sandbox` |

- **Documented trade-off for ad-hoc builds.** When `NEXUS_SIGN_IDENTITY` is unset or `-`, the build copies the app entitlements to `dist/build/NexusDownloadManager.adhoc.entitlements` and adds **`com.apple.security.cs.disable-library-validation`**. Ad-hoc signatures carry no Team ID, and Hardened Runtime library validation rejects the ad-hoc-signed embedded `Sparkle.framework`; without this entitlement the app crashed at launch. **Developer ID builds don't add it** and keep full library validation.

  The consequence is that an ad-hoc build will load libraries that aren't signed by the same team. Use Developer ID builds for distribution where that matters.

- `codesign --verify --deep --strict` runs at the end of every build.

## Dependencies and licenses

| Dependency | Version | License | Linking |
|---|---|---|---|
| GRDB.swift | 7.11.1 (pinned `exact`) | MIT | Swift package, static |
| Sparkle | 2.10.1 (pinned `exact`) | MIT | embedded `Sparkle.framework` (dynamic) |
| libtorrent-rasterbar | 2.0.15 | BSD-3-Clause | static, built by `scripts/build-vendor.sh` |
| OpenSSL | 3.5.4 (LTS) | Apache-2.0 | static (used by libtorrent) |
| Boost | headers only | BSL-1.0 | compile time only |

Vendor source tarballs are pinned by SHA-256 in `scripts/build-vendor.sh`, and the build aborts on a mismatch. `scripts/build-release.sh` checks with `otool -L` that the main executable links nothing outside `/usr/lib`, `/System` and the embedded `Sparkle.framework`.

## Reporting a vulnerability

Please report security problems privately to the maintainers, not in a public issue. Include:

- the affected version (the app's version number, or the `VERSION` file and commit for source builds) and macOS version
- what an attacker can do and what they need (for example "a malicious web page", "a crafted .torrent", "another local user")
- steps or a proof of concept, ideally with a local test server instead of a public site

You'll get an acknowledgement, and fixes are coordinated before any public disclosure. Please don't test against other people's systems or data.
