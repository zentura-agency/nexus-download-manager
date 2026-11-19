# Final acceptance report

**Status: READY WITH DOCUMENTED LIMITATIONS** (for local and direct distribution; **not** for Gatekeeper-friendly public distribution, which needs Developer ID signing and notarization).

| | |
|---|---|
| Version / build | 1.0.0 (build 36), commit 2ce5aa2 |
| DMG | `/Users/joysarkar/Nexus Donwload Manager/dist/release/NexusDownloadManager.dmg` |
| Size | 13,150,730 bytes (13 MB) |
| SHA-256 | `8d0f1d7dcbed8bf030cf6b59b915bca937ff0a109d64a72aae38a68234a6c450` |
| Signing | Ad-hoc with Hardened Runtime. **Not Developer ID signed. Not notarized.** Gatekeeper rejects it, as expected |
| Installed | From the DMG to `/Applications` (build 35 backed up to `dist/backups/`). Launches; signature verified; user data kept (44 records, `integrity_check` ok) |
| Post-install smoke test | Chrome capture of `disk.dmg` through build 36: SHA-256 equal, no Chrome copy |

## Automated tests (final release run)
- Swift: **458 passed, 0 failed** (9 targets).
- Extension (Node): **35 passed, 0 failed**.
- `verify-release.sh`: **26/26 checks passed**.
- A first release attempt failed. Four native-host end-to-end tests failed because the debug `nexus-native-host` had been left unsigned by two of my builds running at the same time, so macOS killed it (exit 137). After a clean rebuild the full suite passed. Recorded here rather than hidden.

## Acceptance matrix
| Area | Result |
|---|---|
| Multi-connection 1/2/4/8/12/16 | PASSED: 4.2 → 59.2 MB/s against a per-connection-limited server; SHA-256 matched on every run |
| Pause / resume / quit-and-relaunch recovery (real UI) | PASSED: resumed with `Range` + `If-Range`, SHA-256 equal |
| Retry (server drops connection), no-range fallback | PASSED: SHA-256 equal |
| Server errors 500 / 503 | PASSED: Failed state with HTTP reason |
| Errors 404 / 403 / unresolvable host in a batch | FAILED → fixed (B16) |
| 408/416/429/502/504, timeout, disk full, permission denied | NOT TESTED live (416 and status handling are covered by automated tests) |
| Chrome B7 regression | PASSED (2 files; declined type correctly falls back to Chrome) |
| Four-browser integration | Chrome PASSED · Brave PASSED · Firefox PASSED (temporary add-on) · Safari PASSED (until Safari quits) |
| YouTube | **BLOCKED: platform restriction**. Detection and messaging fixed (B8, B9) |
| Other streaming platforms | Internet Archive PASSED · DASH-IF/Akamai DASH PASSED · hls.js/Mux HLS PASSED · Vimeo/Dailymotion/Twitch NOT TESTED |
| Direct media | PASSED (mp4, webm, mov, mkv, m4a, mp3, wav; archive.org MP4 matches published checksums) |
| Light / Dark UI | PASSED for main screens; U1 (Low) open; pop-ups not checked in light mode |
| Performance soak (10/20 concurrent, 30 min) | NOT TESTED |
| Database integrity | PASSED |
| Security audit | PASSED for the checks listed in SECURITY_REPORT.md |

## Bugs this session
16 bugs (B1–B16) found in real-browser testing. 15 are fixed, and most were verified live. B14 was a regression from my own B8 fix, caught and fixed. B4 (media-table scroller) has a fix with no visual re-check. U1 (Low, list clips the last column) is open.

## Limitations
1. YouTube video cannot be downloaded: it sends only a signed, IP-bound proprietary stream, and Nexus does not circumvent that. Nexus says so on YouTube pages.
2. Safari: no HLS/DASH detection (no webRequest API), and unsigned extensions are turned off when Safari quits (needs Developer ID).
3. Firefox: the developer-loaded add-on is removed on restart; a permanent install needs Mozilla (AMO) signing.
4. Not notarized: other Macs will block the app until it is Developer ID signed and notarized.

## Manual actions for you
- To distribute: provide a Developer ID certificate and a notarytool profile, then rerun `scripts/build-release.sh`.
- For permanent Firefox use: sign the add-on through addons.mozilla.org.
- Optional: remove the test files in `~/Downloads/Nexus-QA` and set the Nexus download folder back to your preferred location (it is currently `~/Downloads/Nexus-QA`).
