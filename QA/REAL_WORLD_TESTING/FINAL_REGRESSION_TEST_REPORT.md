# Final regression test report

Date: 2026-11-20. Release build **77** (1.0.0). It is compared with Build 71, the last release, which passed the full regression in the previous round.

Statuses used in this report:
- **Fixed and verified**
- **Tested and passed**
- **Partially resolved**
- **Not tested**
- **Blocked**

## Scope of change since Build 71
Only the user-interface module changed: `Sources/NexusUI`, 9 files, 193 lines added and 39 removed. The changes are:
- the download pop-up's keyboard handling (K5 and its review fixes);
- download list column widths (W4, W5);
- the dialog hint colour (L3).

Nothing changed in the following, so their Build 71 results still apply and are backed by the automated tests below:
- the download engine (`NexusCore`);
- media (`NexusMedia`);
- torrents;
- the browser bridge;
- the browser extensions;
- resources, entitlements, `Package.swift` and `Package.resolved`.

## Automated tests (release build 77, `scripts/build-release.sh`)
| Suite | Result | Status |
|---|---|---|
| Swift tests, 9 test targets | **505 passed, 0 failed** (Build 71: 498; 7 tests added this round) | Tested and passed |
| Browser extension tests (`node --test`) | **49 passed, 0 failed** | Tested and passed |
| Release verification (`scripts/verify-release.sh`) | **26/26 checks** | Tested and passed |
| Launch smoke test (bootstrap, SQLite created, torrent session, IPC listening) | passed | Tested and passed |
| Bundle checks (arm64, minimum macOS 14.0, no external dylibs) | passed | Tested and passed |

No existing test expectation was loosened. The changes to existing tests are:
- **Column-fit checks:** now include the real table padding, which makes them stricter.
- **The Return test:** its setup changed because the 0.6 s guard (R3) is a deliberate behaviour change. It also gained a new assertion that Return does nothing right after the pop-up opens.

## Live checks this round
| Area | Check | Result | Status |
|---|---|---|---|
| Browser capture (Chrome) | `disk (1).dmg`, `disk (2).dmg` (full screen), `slides.pptx`, `sheet.xlsx` (release 76 from DMG); release 77 see below | new record each time, SHA-256 equal to the original, quarantined, no Chrome copy | Tested and passed |
| Browser capture cancel | Escape or Cancel in normal and full-screen Chrome; two overlapping pop-ups (Chrome + full-screen Brave) | no records created | Tested and passed |
| Add URL (⌘N) | `table.csv` | completed, SHA-256 equal | Tested and passed |
| HLS (from the extension) | local 2-quality master playlist, 360p chosen | 900,000 bytes, **byte-identical** to the three segments joined | Tested and passed |
| DASH (from the extension) | local manifest, video + audio | MP4 with H.264 + AAC, 360p, 5 s (manifest `PT5S`) | Tested and passed |
| HLS URL pasted into ⌘N | `…/stream.m3u8` | saves the 151-byte playlist, not the video (see F1) | Partially resolved (pre-existing, not a regression) |
| Extension popup | lists page media; buttons and keyboard work | works | Tested and passed |
| Window layouts | 900 × 612, 1240 × 780, 1440 × 880 | see `FINAL_MINIMUM_WINDOW_LAYOUT_REPORT.md` | Fixed and verified |
| Light and Dark dialogs | see `FINAL_LIGHT_MODE_COMPLETE_REPORT.md` | | Fixed and verified |
| Speed limits, queue limits, scheduler, retries, crash recovery, torrents | engine code unchanged since Build 71 | not re-run live this round; covered by the automated tests above and by Build 71's live regression | Not tested (live, this round) |
| Firefox capture | extension is a temporary add-on, gone after restart; Firefox wasn't running | | Not tested (this round) |
| Safari | excluded this round (signing/distribution) | | Blocked (see `FINAL_SAFARI_EXTENSION_REPORT.md`) |

## Data integrity
| Check | Result | Status |
|---|---|---|
| `PRAGMA integrity_check` | ok, after every install | Tested and passed |
| Records kept across installs | install of release 76 from DMG: downloads 53 → 53, activity 172 → 172. Release 77: see the release report | Tested and passed |
| Settings unchanged | download folder `~/Downloads`, 4 simultaneous downloads, Main Queue 4, speed limit 0, theme System | Tested and passed |
| Records created by this QA run | test downloads from `127.0.0.1:8766` (disk (1)/(2).dmg, table.csv, sheet.xlsx, slides.pptx, stream.m3u8, the 360p .ts and .mp4) are kept, as in earlier rounds; no user data was deleted | — |

## Findings
- **F1, open, pre-existing.** A manifest URL (`.m3u8` / `.mpd`) typed into the ⌘N dialog is downloaded as a plain file, the 151-byte playlist. HLS and DASH are only recognised when they come from the browser extension. The ⌘N code has never routed manifest URLs to the media downloader, and this was unchanged since Build 71. It was not fixed in this release.

  Suggested fix: when the URL or its probed MIME type is HLS or DASH, open the existing quality picker instead of a plain download.
- **QA incident, no effect.** During one test, VS Code had come to the front, so two Return key presses meant for Chrome went to it. No file was open and the chat box was empty, so nothing changed. From then on, the harness confirmed the target app was in front before sending any key.
