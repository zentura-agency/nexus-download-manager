# Final acceptance report (Build 37)

**Decision: READY WITH DOCUMENTED LIMITATIONS**, for local and direct use. It is not ready for public distribution, because the app is not Developer ID signed or notarized.

| | |
|---|---|
| Version / build | 1.0.0, build 49, commit 05ec86e |
| DMG | `/Users/joysarkar/Nexus Donwload Manager/dist/release/NexusDownloadManager.dmg` |
| Size | 13,201,268 bytes (13 MB) |
| SHA-256 | `f02247e7cffe355688b747ca121621defb8f96505c6ffc72e80281cd792ef9eb` |
| Previous release | Build 36 DMG kept in `dist/backups/release-build36/` |
| Signing | Ad-hoc with Hardened Runtime. **Not Developer ID signed. Not notarized.** |
| Install | From the DMG to `/Applications`; launches; signature and native helper verified; 27 downloads and 306 history events kept; database integrity ok |
| Tests | 478 Swift + 43 extension tests pass; 26/26 release checks |

## Fixed in Build 37
- B17–B27: naming, wording, button, duplicates, quality window, and engine fixes.
- U1–U5: layout and wording fixes.

Details are in BUG_TRACKER.md.

## Still open
- **U2:** two concurrency limits with no explanation.
- **U6:** feed-page file names (named after the tab, not the post).

The rest are in KNOWN_LIMITATIONS.md, including that YouTube can't be downloaded.

## Reports
- `BUILD_37_EXECUTION_CHECKLIST.md`
- `BUILD_37_TEST_RESULTS.md`
- `MEDIA_DETECTION_CAPABILITY_MATRIX.md`
- `BROWSER_COMPATIBILITY_MATRIX.md`
- `STREAMING_PLATFORM_COMPATIBILITY.md`
- `KNOWN_LIMITATIONS.md`
- `SECURITY_REVIEW.md`
- `PERFORMANCE_REPORT.md`
- `BUG_TRACKER.md`
- `BUILD_HISTORY.md`
