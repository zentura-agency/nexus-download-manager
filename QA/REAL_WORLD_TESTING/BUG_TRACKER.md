# Bug tracker — real-world testing

Severity: Critical · High · Medium · Low. Status: Open · Fixed (build N) · Verified (build N, live retest passed).

| ID | Severity | Area | Summary | Status |
|---|---|---|---|---|
| B1 | High | App / pop-ups | "Download File Info" pop-up opened on another Space when the browser was full-screen — invisible to the user | Verified (build 27) |
| B2 | Low | Extension popup | "Capture downloads" and "Download button…" rows crammed together, no spacing | Fixed (build 27), visual recheck pending |
| B3 | Low | Media pop-up | Direct media files showed no size ("—") in the renditions table | Verified (build 28) |
| B4 | Low | Media pop-up | Renditions table wider than the panel: horizontal scrollbar, first column truncated | Partially fixed (build 28); follow-up committed, not yet installed |
| B5 | Medium | Extension (MV3) | Detected-media list lost when Chrome suspended the idle service worker; panel then showed only the video's own source | Verified (build 28) |
| B6 | Low | App / permissions | macOS Local Network prompt appeared with generic text and no explanation | Fixed (committed, not yet installed) |
| B7 | Medium | Extension (Chromium) | With "Ask where to save each file" on (Brave, real profile), the browser's own Save As sheet stayed open after Nexus took the download | Verified (build 30) |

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

## Not app bugs (recorded for transparency)
- Safari: the extension is hidden again after Safari quits, because Safari turns "Allow unsigned extensions" off on every quit. Persisting needs a Developer ID–signed, notarized build (not available in this environment).
- Safari has no `webRequest`, so HLS/DASH manifests loaded by script are not listed in Safari (direct `<video>/<audio>` sources are). Chrome, Brave and Firefox list them.
- "Download all links" deliberately offers only file-type links (archives, programs, media, documents); `.bin`, images, `.txt/.csv/.json` are filtered — 18 of the page's 27 links.
- Test harness: zsh word-splitting broke the first capture loop; window finder used a stale PID; `clip.webm` missing from the reference checksum list (file was byte-identical); DevTools page-vs-viewport coordinates. All fixed in the harness.
- Chrome opens `.mkv`/`.mp4`/`.pdf`/images inline when a plain link is clicked — no download event exists, so Nexus is (correctly) not involved; those types are handed over with the context menu or the in-page button.
