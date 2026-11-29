# UI, keyboard and theme testing

Date: 2026-11-29.

Builds covered:
- **Build 97** (1.0.0, commit `8c2374e`), installed with `scripts/install-latest.sh` at 11:14 and run as a QA instance. GUI session 11:20–12:00.
- **Commit `1535893`** (19:32): the fix for the accessibility freeze. CI run 46268635908 on `80b0310` passed with it.
- **Build 120** (commit `11dd58a`, installed 23:04): contains the fix. Live re-check at 23:06 (section 7).
- **Builds 121 and 122** change only the browser extension compared with build 120 (`git diff 11dd58a..b7c625e`), so the app results for build 120 hold for them.

Environment: MacBook with Apple silicon, macOS 27.2.1. QA profile `NEXUS_DATA_DIR=/tmp/nxqa`, downloads in `/tmp/nxqa-dl`, local test servers on 127.0.0.1. The user's own data was untouched.

Method: a test tool drove the app with synthetic input, and screenshots record the results. VoiceOver was not used.

Statuses used in this report:
- **PASS**
- **FAIL**
- **NOT TESTED**

## Summary
| Check | Result | Evidence |
|---|---|---|
| Themes: light, dark, system; the choice is kept | PASS | section 1 |
| Window resize and minimum window size | NOT TESTED (this build) | section 2 |
| Details panel: source, segments, safety | PASS, with two cosmetic observations | section 3 |
| Keyboard: Tab, Shift+Tab, Escape, Return, ⌘W | PASS | section 4 |
| Focus | PASS in the ⌘N sheet. Full Keyboard Access: NOT TESTED | section 4 |
| Dialogs and alerts | PASS, in the dark theme | section 5 |
| Overflow | PASS at the window size used | section 6 |
| Accessibility freeze | FAIL in build 97. Fixed in `1535893`. PASS live on build 120 | section 7 |
| VoiceOver end to end | NOT TESTED | section 8 |

## 1. Themes
Settings → General → Theme offers System, Light and Dark.

| Check | Result | Evidence |
|---|---|---|
| Light | PASS: the main window, the Details panel and Settings turn light | G4-light-main.png, G4-light-settings.png |
| Dark | PASS | G5-dark-settings.png |
| System | PASS | log |
| The choice is kept | PASS. The theme is part of the app settings, which are saved in the QA profile's database | log; `AppSettings.theme`, `SettingsService` |
| Sheets and alerts in the light theme | NOT TESTED: only the two G4 screenshots are light; every sheet and alert screenshot of this session is dark | screenshots |

## 2. Window size
| Check | Result | Evidence |
|---|---|---|
| Window resize | NOT TESTED (this build) | log |
| Minimum window size | NOT TESTED (this build). Last checked on builds 74–77 (FINAL_MINIMUM_WINDOW_LAYOUT_REPORT.md, 2026-11-20) | log |

## 3. Details panel
| Check | Result | Evidence |
|---|---|---|
| Overview while downloading | PASS: name, "Downloading", 26.2 MB of 41.9 MB, 62.4 %, speed, time left, 8 connections | F1-details-running.png |
| Segments, live | PASS: "8 ranges · 8 active connections", each range with its byte span and progress | F1-details-running.png; log |
| Segments, server without ranges | PASS: "The server doesn't support ranges; a single connection is used." | G2-details-safety.png |
| Source | PASS: URL, final URL, referrer, type, HTTP status, resumable, ETag, Last-Modified, MIME type | F1-details-running.png, G2-details-safety.png |
| File | PASS: file name, destination, category, queue, priority, connections, speed limit | G2-details-safety.png, F2-after-cancel.png |
| Safety Check section | PASS: for an unsigned Setup.dmg, the Gatekeeper report "unsigned — Not signed: macOS will block it…" | log. The section sits below the part of the panel visible in G2-details-safety.png |
| After Cancel | PASS: "Cancelled" at 5.9 MB of 41.9 MB; Retry and Reveal stay available | F2-after-cancel.png |

Cosmetic observations. I found these in the screenshots while writing this report. They are open and not yet filed.
- The Segments header has no singular form. One range reads "1 ranges · 0 active connections" (G3-after-escape.png). `DownloadDetailView.swift` builds the text as `"\(segments.count) ranges · …"`. Earlier in the session, the same completed Setup.dmg showed "The server doesn't support ranges; a single connection is used." instead (G2-details-safety.png, 11:28). The log doesn't record why the text changed.
- After Cancel, Segments says "Segment details appear once the download starts.", although this download had started (F2-after-cancel.png).

## 4. Keyboard and focus
| Check | Result | Evidence |
|---|---|---|
| Focus when ⌘N opens | PASS: the insertion point is in the URL field | B2-field-abc.png |
| Tab and Shift+Tab in ⌘N | PASS: focus moves from URL to File name, and back with Shift+Tab | log |
| Escape | PASS: closes sheets | log; G3-after-escape.png |
| Cancel button | PASS: closes sheets | log |
| Return in the ⌘N URL field | PASS (as designed): fills in the file name from the address and doesn't start the download. Only browser pop-ups start the download on Return (fix K5b, `7dd817e`) | log; FINAL_KEYBOARD_FOCUS_REPORT.md |
| ⌘W in Settings | PASS: closes the Settings window | log |
| Return and Escape on the safety alerts | NOT TESTED: needs keyboard input or windows in front, which were not sent while the Mac was in use | — |
| Tab order in other sheets (Batch Download, playlist chooser, quality picker) | NOT TESTED: needs keyboard input or windows in front, which were not sent while the Mac was in use | — |
| Focus ring with Full Keyboard Access on | NOT TESTED | — |

Note on B6-after-escape.png: it is identical to B5-state.png, taken 20 s earlier (11:30:09 and 11:30:29). Both show the "Couldn't Read This Video" sheet still open. So this screenshot is not evidence for Escape. The Escape result above rests on the log and on G3-after-escape.png. This sheet state is the one that triggers the accessibility freeze (section 7). The log doesn't say whether the app was frozen at 11:30. Escape on this sheet is re-checked on the final build.

Test tool note: the tool's synthetic ⌘N left the Command key flag set. The next typed characters arrived as shortcuts, so the URL field stayed empty (B2-field-abc.png). The tool was fixed to send separate key-down and key-up events for modifier keys. This was not an app bug.

## 5. Dialogs and alerts
| Check | Result | Evidence |
|---|---|---|
| First-use "Install site video support" | PASS: a sheet with Install and Continue (the default button, blue) and Cancel | C2-after-download.png |
| Quality picker | PASS: the video's title as the heading; Video and Audio only; Reload Qualities, Cancel, Download | AX1-picker-open.png |
| Media sheet while reading, and after an error | PASS: "Reading the video page…" with a spinner; then "Couldn't Read This Video" with a plain reason; Download stays disabled | AX2-error-state.png (despite its name, it shows the reading state), B5-state.png |
| Safety notice in New Download | PASS: "Be careful with this download" with its reasons (http, bare IP address) and a "Trust 127.0.0.1" button | S1-safety-notice.png; log |
| Risky single download | PASS: "Download this file anyway?" with Download Anyway (red) and Cancel. Cancel added no record | S2-safety-alert.png; log |
| Risky file in a batch | PASS: "Add these programs anyway?" with Cancel and Add Anyway (red). Add Anyway added the 3 files, and all completed | BA2-risk-alert.png; log |
| Batch Download sheet for a folder page | PASS: "Found 5 files", file-type chips, a subfolder named after the page, a warning line for the risky file | BA1-folder-page.png, BA2-risk-alert.png; log |
| Playlist chooser | PASS: 42 items, a filter, Select All and Select None, an "Up to" quality menu, a folder named after the playlist | P1-playlist-chooser.png; log |
| Update window (local update test, throwaway copy) | PASS: release notes with Skip This Version, Remind Me Later and Install Update; then "Ready to Install" | U1-update-alert.png, U2-ready-to-install.png, C3-update-alert-check-now.png; log |
| The same sheets and alerts in the light theme | NOT TESTED | section 1 |

## 6. Overflow
| Check | Result | Evidence |
|---|---|---|
| Long file names in the list | PASS: shortened in the middle with "…", keeping the start and the extension (for example "Me at…p].mp4") | G3-after-escape.png |
| Long addresses in the Details panel | PASS: they wrap onto a second line | G2-details-safety.png |
| Long video titles in the browser panel | PASS: they stop after two lines with "…" | 05_BROWSER_EXTENSION_TESTING.md, section 5 |
| Other window sizes | NOT TESTED (this build) | section 2 |

## 7. Accessibility freeze
**Symptom.** Twice, after sessions of about 10 minutes, the app's main thread spent minutes at 100 % CPU inside one accessibility request. The UI did not respond. The time went to `NSHostingView.accessibilityChildren` → SwiftUI `accessibilityNodes` → nested `PairPreferenceCombiner`. A fresh launch was fast in every state measured: at most 0.35 s for about 400 elements.

**Root cause.**
- The empty-state view (`EmptyStateView`) used SwiftUI's `ContentUnavailableView`.
- When that view appears in a sheet after the sheet's first render, it closes an AttributeGraph cycle. This happens when the media sheet goes from "Reading the video page…" to "Couldn't Read This Video".
- The cycle runs between the sheet's root layout, which reads its content's toolbar setting, and the view's own size-fitting layout.
- The next accessibility request on the sheet never returns, and the app freezes. Any app that reads the screen can send that request: VoiceOver, password managers, window managers.
- Reproduced in a harness, without the GUI: 9 of 9 runs hung, with 4.5 million AttributeGraph cycle detections in 20 s.

**Fix** (`1535893`): `EmptyStateView` is built from plain stacks (`Sources/NexusUI/Components/StateViews.swift`). The CHANGELOG for 1.0.0 lists it under Accessibility.

| Check | Result | Evidence |
|---|---|---|
| The freeze in build 97 | FAIL: seen twice in the GUI session | log |
| The same request with the fix | PASS: 2 ms, no cycles | log; commit `1535893` |
| Guard test | PASS: `DesignSystemTests.emptyStateAvoidsContentUnavailableView`, "Empty state is built without ContentUnavailableView (accessibility hang in sheets)" | `Tests/NexusUITests/DesignSystemTests.swift` |
| CI with the fix | PASS: run 46268635908 on `80b0310` | log |
| The fix in an installed build | PASS: build 120 and later | install report `install-20261129-230446` |
| Live re-check | PASS (build 120): ⌘N → `https://example.com/` → Find Videos → "Couldn't Read This Video" on screen. While it showed, the QA tool walked the whole accessibility tree three times, as a screen reader would: 224 elements in 0.31, 0.28 and 0.29 s. CPU went back to 0.5%; the app stayed responsive. (Build 97 hung on the first such request.) VoiceOver itself was not used | R2-error-sheet.png; log |

AX1-picker-open.png and AX2-error-state.png show the sheet states involved: the picker, and the sheet while it reads the video page, before the message appears.

## 8. VoiceOver
NOT TESTED end to end. A full pass needs VoiceOver's speech read back. That needs "Allow VoiceOver to be controlled with AppleScript", a macOS setting that earlier rounds did not turn on (BUILD_50_ACCESSIBILITY_REPORT.md). The README states the limitation: "Not tested with VoiceOver end to end."

VoiceOver is one of the apps that could trigger the freeze in section 7.

## Open items
NOT TESTED:
- Escape on the "Couldn't Read This Video" sheet, the light theme on sheets and alerts, Return and Escape on the safety alerts, and the tab order in Batch Download, the playlist chooser and the quality picker. Reason: they need keyboard input or the app in front, and the Mac was in use.
- **Window resize and minimum window size (this build).** Not run in the build-97 GUI session (11:20–12:00). The afternoon went to CI, fixes and the release-candidate review. Last checked on builds 74–77. Planned for the final build.
- **VoiceOver end to end.** It needs AppleScript control of VoiceOver, a macOS setting (section 8).
- **Full Keyboard Access on.** It needs a change to the macOS keyboard navigation setting, which was not part of this session.

Open, cosmetic, not yet filed:
- "1 ranges" in the Segments header (section 3).
- "Segment details appear once the download starts." after Cancel (section 3).
