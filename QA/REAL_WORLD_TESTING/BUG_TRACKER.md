# Bug tracker — real-world testing

Severity: Critical · High · Medium · Low. Status: Open · Fixed (build N) · Verified (build N, live retest passed).

| ID | Severity | Area | Summary | Status |
|---|---|---|---|---|
| B1 | High | App / pop-ups | "Download File Info" pop-up opened on another Space when the browser was full-screen — invisible to the user | Verified (build 27) |
| B2 | Low | Extension popup | "Capture downloads" and "Download button…" rows crammed together, no spacing | Fixed (build 27), visual recheck pending |
| B3 | Low | Media pop-up | Direct media files showed no size ("—") in the renditions table | Verified (build 28) |
| B4 | Low | Media pop-up | Renditions table wider than the panel: horizontal scrollbar, first column truncated | Still showed a scroller on build 33 (archive.org MP4); fixed-width columns in commit 52a0df6, retest pending |
| B5 | Medium | Extension (MV3) | Detected-media list lost when Chrome suspended the idle service worker; panel then showed only the video's own source | Verified (build 28) |
| B6 | Low | App / permissions | macOS Local Network prompt appeared with generic text and no explanation | Fixed (committed, not yet installed) |
| B7 | Medium | Extension (Chromium) | With "Ask where to save each file" on (Brave, real profile), the browser's own Save As sheet stayed open after Nexus took the download | Verified (Brave build 30; Chrome build 35: archive.zip and image.iso, no Save As, no duplicate; declined `.bin` correctly falls back to Chrome's own dialog) |
| B8 | Medium | Extension (media) | YouTube: 4 interface sound effects (6–7 KB mp3) listed as "media on this page"; the video was not | Verified (build 32) |
| B9 | Medium | Extension (media) | YouTube: no explanation why the video can't be downloaded; overlay suggested "play and try again" | Verified (build 32); duplicate hint fixed in build 33 |
| B10 | Low | Extension (media) | archive.org: one MP4 listed 3× (stable `/serve/` link + mirror hosts) | Popup fixed (build 33); in-page panel fixed (commit 52a0df6) |
| B11 | Low | Extension popup | Long media names pushed the Download button outside the popup | Fixed (build 33) |
| B12 | Medium | Extension (media) | No in-page download button / element detection for players inside shadow DOM (archive.org) | Verified (build 33) |
| B13 | High | Extension (media) | MediaSource players: every DASH/HLS segment listed as a separate "video"; the manifest was pushed out of the 50-item list | Verified (build 35, Firefox DASH-IF and Brave hls.js) |
| B14 | High | Extension (media) | Regression from the B8 fix (builds 32–34): network-only items under 32 KB were dropped before their kind was known, so small HLS/DASH manifests (`bbb_30fps.mpd`, 3.06 KB) were never listed | Verified (build 35) |
| B15 | Low | Media pop-up | Resolution and bitrate shown with thousands separators ("3,840×2,160", "14,998 kbps") and truncated | Fixed (a96477c), unit tested; in final build |
| B16 | Medium | Batch add | 8 confirmed links → banner "5 downloads added" (success); the 3 rejected links (404, 403, unresolvable host) were never mentioned | Fixed (a96477c): banner "Some links weren't added: 5 of 8 … 3 links failed"; unit tested; in final build |
| U1 | Low | Download list | The list scrolls sideways slightly; the last column (Category) clips | Fixed (build 38): Name is the only flexible column; layout test |
| B17 | High | Media naming | Streams saved under the playlist's name ("hls [1080p].ts") instead of the page title; the page title never reached the app | Verified (build 42: "hls.js demo.ts") |
| B18 | Medium | Wording | Technical labels (hls-1080p-8cb25.m3u8, HLS/DASH, Codecs, Est. Size, Retry, "Download File Info", playlist sizes shown as video sizes) | Fixed (build 39), seen live |
| B19 | Medium | In-page button | Appeared only on hover; could not be moved or closed | Verified (build 40: shows on load, real mouse drag, ×) |
| B20 | Medium | In-page list | One video listed 3× as identical "Video – choose quality" (single-quality playlists without names) | Verified (build 41: one entry) |
| B21 | Low | Quality window | Single-quality stream showed "Stream" with empty columns | Fixed (build 42), unit tested; not opened live |
| B22 | High | Engine | Server that always cuts the body short: download stuck "downloading" forever | Verified (build 43 live; test) |
| B23 | Medium | Engine | 429/503/500 at the start of a download failed without any retry | Fixed (build 43), test; Retry-After honored mid-transfer only |
| B24 | Medium | Engine | Raising a queue's limit did not start waiting downloads until restart | Verified (build 44 live: 4 → 15 active) |
| B25 | High | Engine | New download's size check waited forever while other downloads filled the host's 32 connections | Verified (build 47 live: instant probe with 15 busy; test) |
| B26 | High | Engine | Mac idle-slept during downloads (everything paused ~22:10–22:51) | Verified (build 45: assertion "Nexus Download Manager is downloading"; pmset "sleep prevented by NexusDownloadManager") |
| U2 | Low | Settings wording | "Simultaneous downloads" = 15 had no effect while the Main Queue allowed 4; nothing explains the two limits | Verified (build 52+: explanation in Settings and Scheduler) |
| U3 | Medium | Folder picker | "Choose…" picker opened behind the floating download pop-up | Verified (build 47: sheet attached in front) |
| T1 | — | Toolchain | `swift build --build-tests` sometimes leaves debug executables unsigned → SIGKILL in native-host tests | Workaround in release script (re-sign test binaries only) |
| B27 | High | Engine | Downloads added later stayed at 0 % while earlier ones held every connection slot | Fixed (build 47); test fails on old code, passes on new; live: all 15 progressed |
| U4 | Low | Wording | Disk-space error showed raw byte counts | Fixed (U4 commit), tested |
| U5 | Low | Wording | Live broadcasts: "Couldn't Inspect Media / Unsupported: live streams" | Fixed (build 49), tested; live refusal seen on Twitch |
| B28 | Critical | List commands | Downloads > Remove Selected (⌘⌫) acted on a selection hidden behind the Dashboard and removed several entries without confirmation (all 28 list entries vanished at 00:01; files kept) | Fixed (build 53), tests |
| B29 | Medium | Download list | Finished downloads showed as "Queued" (add screens overwrote newer engine state) | Verified (build 54) |
| B30 | High | Engine | A lowered limit kept every running download going | Verified (build 55) |
| B31 | High | Extension | In-page button invisible on Reddit (page hides undefined custom elements) | Verified (build 56) |
| B32 | Medium | Naming | Title text before "/" or ":" was dropped | Verified (build 57) |
| B33 | High | Engine | Speed limits ignored by HLS/DASH | Verified (build 58) |
| B35 | Medium | Engine | Uneven bandwidth when the connection pool is crowded (118 vs 27 KB/s) | Fixed (build 64), test fails on old code |
| B36 | High | Naming | Download failed when its name reached 255 bytes (temporary name too long; X) | Verified (build 65, X live) |
| U6 | Low | Media naming | Feed pages named the file after the tab | Verified (build 57: "Buster gets busted.mp4") |
| U7 | Low | Scheduler | "8 waiting" while all 8 were downloading | Fixed (build 55) |
| U8 | Low | In-page list | Clicked player's own file not listed first | Fixed (build 57) |
| U9 | Low | Quality window | Bitrate cut off ("14998 kb…") | Fixed (build 59), test |
| U10 | Medium | Naming | X post text used as a 250-character file name | Verified (build 65) |
| U11 | Low | Wording | Facebook/Instagram said "play the video, then try again" while playing | Fixed (build 64) |
| U12 | Low | In-page list | X listed stream pieces (HXg…mp4) next to its stream | Verified (build 65) |

## Details

### B1 — Pop-up hidden behind full-screen browser
- **Reproduce:** Chrome full-screen (its own Space) → click a captured download link (e.g. `archive.zip` on the QA page).
- **Observed:** nothing appears; the window list shows `Download File Info layer=3 onscreen=false` on the desktop Space. The browser's download was already cancelled, so the user sees nothing at all.
- **Root cause:** `DownloadPromptPresenter` used an activating panel with `collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]` and called `NSApp.activate`, which moves focus toward Nexus's own Space; the panel could not join the full-screen Space.
- **Fix:** non-activating `PromptPanel` (can become key without activating the app), `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`, no `NSApp.activate`.
- **Regression test:** `DownloadPromptTests.prompts` asserts the collection behaviour, `.nonactivatingPanel` and `canBecomeKey`.
- **Verification:** build 27, real Chrome profile in full-screen: pop-up `onscreen=true`, download confirmed, file SHA-256 matches.

### B2 — Extension popup spacing
- **Observed:** in Chrome's toolbar popup, the two toggle rows had no gap or separator.
- **Fix:** `popup.css` — spacing and divider between stacked toggle rows; label column layout.

### B3 — Media pop-up missing size for direct files
- **Observed:** `clip.mp4` row showed "—" for every detail including Est. Size.
- **Root cause:** direct-file variants have no manifest data; the size the browser or server knows was never used.
- **Fix:** `MediaSheetViewModel.fillSizes` uses the browser-reported size, else a HEAD/range probe through the download engine.
- **Regression test:** `MediaSizeTests.fill`. **Verified:** build 28 shows "444 KB".

### B4 — Media table overflow
- **Fix 1 (build 28):** explicit column widths — first column no longer truncated; a scrollbar remained.
- **Fix 2 (committed):** removed the redundant Type column (kind is shown in the Quality cell).

### B5 — Media list lost after service-worker suspension (Chrome MV3)
- **Reproduce:** load the QA page, wait > 30 s, click "Download this video" → panel lists only `clip.mp4`. Immediately after a reload it lists all five items.
- **Root cause:** per-tab media candidates lived only in the background service worker's memory; Chrome suspends idle MV3 workers (~30 s), discarding them. Also, cache hits never fire `webRequest.onHeadersReceived`.
- **Fix:** mirror per-tab media to `storage.session` and restore on demand; also listen to `onResponseStarted` (fires for cache hits).
- **Verification:** build 28, real Chrome profile: page loaded, 40 s idle, panel lists HLS, DASH, video and both audio files.

### B6 — Unexplained Local Network prompt
- **Observed:** after installing a new build, macOS asked "Allow NexusDownloadManager to find devices on local networks?" with generic text.
- **Cause:** BitTorrent Local Peer Discovery (LAN multicast). Each new ad-hoc signature is a new app identity for macOS, so the prompt reappears per build.
- **Fix:** `NSLocalNetworkUsageDescription` explaining it is only for BitTorrent LAN peers / optional port mapping. During testing the prompt was answered **Don't Allow** (privacy-preserving); loopback testing is unaffected.

### B7 — Stale browser Save As dialog after takeover (Chromium, "Ask where to save")
- **Reproduce:** Brave 158 real profile (its "ask where to save" behaviour is on; left unchanged) → click `archive.zip` → confirm in Nexus's Download File Info → bring Brave forward.
- **Observed:** Brave shows "127.0.0.1:8766 wants to save — archive" (Save As) although Nexus already downloaded the file. Pressing Save or Cancel wrote no duplicate (checked `~/Downloads`), but the user sees a second, meaningless dialog.
- **Root cause:** takeover ran in `downloads.onCreated`; Chromium had already started the filename/Save As step, and cancelling the item does not dismiss that sheet.
- **Fix:** on Chromium the takeover runs in `downloads.onDeterminingFilename`, which Chromium calls *before* its Save As dialog and waits on. `suggest()` is withheld only when Nexus accepted and the browser copy was cancelled; declined, ineligible or failed cases call `suggest()` so the browser continues normally. Firefox (no such API) keeps `onCreated`.
- **Regression tests:** `BrowserExtensions/tests/background.test.mjs` (4 tests; 3 fail on the old code, all pass on the fix).

### B8/B9: YouTube
See VIDEO_MEDIA_DETECTION_REPORT.md. YouTube sends video only as `application/vnd.yt-ump` (signed, IP-bound POST requests into a MediaSource player). Nexus does not work around that. B8 drops network-only media under 32 KB (interface sounds); page `<video>/<audio>` elements are always kept. B9 shows an honest notice on YouTube pages. Tests: `policy.test.mjs` B8, B9.

### B10–B12: Internet Archive (Brave)
- B10: direct files with the same decoded name, the same site and a compatible size are merged (`sameMediaResource`), in the background list and in the in-page panel. Manifests are never merged.
- B11: `min-width: 0` on the flex/grid row, so long names get an ellipsis.
- B12: console evidence: `document.querySelectorAll('video')` = 0; the `<video>` is 3 shadow roots deep. Fix: bounded `queryAllDeep` in both content scripts.

### B13: MediaSource segments (Firefox, DASH-IF reference player)
- **Reproduce:** `reference.dashif.org` player with `dash.akamaized.net/akamai/bbb_30fps/bbb_30fps.mpd` → play → "Download this video".
- **Observed:** the list was filled with `bbb_30fps_3840x2160_12000k_N.m4v` segments (about 6 MB each), and there was no DASH entry.
- **Root cause:** the player fetches segments with XHR, labelled `video/mp4`. Each segment was listed as a direct file and added to the front of a 50-item list, so the earlier `.mpd` was pushed out.
- **Fix:** direct media fetched by XHR/fetch is treated as a stream segment and skipped (`isStreamSegment`). Element-loaded (`media`) files and manifests remain. Trimming drops direct files before manifests (`trimMediaItems`).

### B14: manifest regression from B8
Evidence: Firefox Network monitor showed `bbb_30fps.mpd`, type `dash`, 3.06 kB (from cache), but the in-page panel said "No downloadable stream found yet". The B8 size filter ran before the media kind was computed, so it applied to manifests too. Fix: the filter applies only to direct audio/video. Regression test: `policy.test.mjs` B14. This failure was introduced by my own B8 change; it is recorded here as found, not hidden.

## Not app bugs (recorded for transparency)
- Safari: the extension is hidden again after Safari quits, because Safari turns "Allow unsigned extensions" off on every quit. Persisting needs a Developer ID–signed, notarized build (not available in this environment).
- Safari has no `webRequest`, so HLS/DASH manifests loaded by script are not listed in Safari (direct `<video>/<audio>` sources are). Chrome, Brave and Firefox list them.
- "Download all links" deliberately offers only file-type links (archives, programs, media, documents); `.bin`, images, `.txt/.csv/.json` are filtered — 18 of the page's 27 links.
- Test harness: zsh word-splitting broke the first capture loop; window finder used a stale PID; `clip.webm` missing from the reference checksum list (file was byte-identical); DevTools page-vs-viewport coordinates. All fixed in the harness.
- Chrome opens `.mkv`/`.mp4`/`.pdf`/images inline when a plain link is clicked — no download event exists, so Nexus is (correctly) not involved; those types are handed over with the context menu or the in-page button.
