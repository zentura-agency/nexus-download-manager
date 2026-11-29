# 06 — End-to-end download testing

**Date:** 2026-11-29
**Objective:** Follow complete download journeys, from an address to a checked file on disk. The journeys are a new address, a playlist, a folder page, a risky file, pause and resume, cancel, audio only and the hand-off from the browser. This report also records the child-process bug that CI found.
**Builds covered:**
- 1.0.0 build 97 (commit `8c2374e`): GUI journeys on the QA instance (11:22–11:52) and the live engine suite (11:17–11:22). Build 97 was installed at 11:14 with `scripts/install-latest.sh` (`dist/install-reports/install-20261129-111447.txt`).
- The child-process fix `52d009d` is in build 109 (commit `3ea60ad`). It was verified on CI: green at `cc1ba66` (run 46266497522) and at `80b0310` (run 46268635908). Build 109 was not installed, and no GUI journey ran on it.
- 1.0.0 build 120 (commit `11dd58a`, installed 23:04): ⌘N re-checks and the accessibility-freeze re-check (QA instance, 23:05–23:06).
- 1.0.0 build 121 (commit `1e128ad`, installed 23:20): journey F1 in Chrome, Brave and Firefox (23:22–23:27). It has the child-process fixes `52d009d` and `c6c3465`. Builds 121 and 122 change only the browser extension compared with build 120 (`git diff 11dd58a..b7c625e`).
- Every build is ad-hoc signed. There is no Developer ID signing and no notarization.

**Environment:** MacBook with Apple silicon, macOS 27.2.1. QA profile `NEXUS_DATA_DIR=/tmp/nxqa`, downloads in `/tmp/nxqa-dl`. There were three local test servers on 127.0.0.1: a folder listing (Python web server, port 8766), a throttled server with range support (port 8767) and a slow server (port 8768, 50 KB/s per connection). The live engine suite used its own throwaway folder under `/tmp`. The user's own Nexus data, settings and browser profiles were not used.
**Legend:** PASS · FAIL · NOT TESTED. F1–F5 are the journey labels used in the evidence log.

## Summary
| Check | Result | Evidence |
|---|---|---|
| F1 Browser → Nexus → quality → download | PASS (build 121): Chrome and Firefox 240p MP4, Brave M4A; ffprobe | Section 9; 05_BROWSER_EXTENSION_TESTING.md section 10 |
| F2 New address → quality → download | PASS | B3-video-url.png, D1-picker.png, G1-all-downloads.png; ffprobe |
| Playlist → chooser → 2 downloads | PASS | P1-playlist-chooser.png, P2-two-selected.png, G1-all-downloads.png |
| Folder page → several files → safety alert → Gatekeeper report | PASS | BA1-folder-page.png, BA2-risk-alert.png, G1-all-downloads.png, G2-details-safety.png |
| One risky file → warning → alert → Cancel | PASS | S1-safety-notice.png, S2-safety-alert.png |
| Virus scan (ClamAV) after a download | NOT TESTED | It needs ClamAV installed. No scan was recorded in this round |
| F3 Audio only | PASS: engine (live suite test 3) and GUI M4A download (build 121, from Brave). MP3 through the GUI: NOT TESTED | Section 8; D2-audio-rows.png |
| F4 Pause → resume → completion | PASS | SHA-256 of the result equals the original's |
| F5 Cancel → cleanup | PASS | F2-after-cancel.png; the partial file was deleted |
| Site video: engine pause → resume → cancel | PASS | Live suite test 4 |
| Child-process output loss, found by CI | PASS on CI after fix `52d009d`. The MAJOR review finding (a straggler holding `run()`) is fixed in `c6c3465`, with tests | Section 10 |

## 1. New address → quality → download (F2)
Steps, 11:22–11:25: ⌘N, paste a YouTube video address, then Download. This profile had no site tools yet, so Nexus first asked to install them. Then pick 240p and Download.

| Check | Result | Evidence |
|---|---|---|
| ⌘N reads the address as a YouTube video page | PASS | "YouTube page: Download shows its video and audio qualities". Probe is disabled, File name says "Named after the video", and Category is "Automatic (Videos or Music)" (B3-video-url.png, 11:22) |
| First use on a profile without site tools | PASS | Download opened "Install site video support" with Install and Continue (C2-after-download.png, 11:23). Details are under criterion C (03_FIRST_TIME_TOOL_INSTALLATION.md) |
| Picker | PASS | 240p and 144p video rows, and the audio rows (D1-picker.png, D2-audio-rows.png, 11:25) |
| Download 240p | PASS | "Me at the zoo [240p].mp4" completed in about 4 s, in `/tmp/nxqa-dl/Videos`. The list shows it as Completed, 636 KB, added at 11:25 (G1-all-downloads.png) |
| File content | PASS | ffprobe: H.264 320×240 + AAC, 19.06 s |
| Quarantine flag on the file | PASS | `0081;…;Nexus Download Manager` |

Only YouTube was downloaded through the GUI. The live engine suite downloaded from all five sites (04_QUALITY_PICKER_ALL_PLATFORMS.md, section 2).

## 2. Playlist → chooser → downloads
| Check | Result | Evidence |
|---|---|---|
| ⌘N with the NASA channel's Shorts address | PASS | "YouTube playlist: Download lists its videos to choose from." |
| Chooser | PASS | "NASA - Shorts", 42 of 42 selected, "Folder named after the playlist" ticked (P1-playlist-chooser.png, 11:26) |
| Choose 2 items at "Up to 480p" | PASS | "2 of 42 selected", and the button reads "Download 2 Videos" (P2-two-selected.png, 11:27) |
| Both downloads complete | PASS | Both are in `Videos/NASA - Shorts/`. "01 - Become a NASA Astronaut!.mp4": 480×854, 63.5 s, 5.2 MB. "02 - From the Moon to the 50-Yard Line.mp4": 480×854, 38.8 s, 4.8 MB. Both were added at 11:27 and show Completed (G1-all-downloads.png) |
| Names and folder | PASS | Numbered by playlist position, in a folder named after the playlist |

## 3. Folder page → several files → safety alert → Gatekeeper report
A local folder listing (Python web server on 127.0.0.1:8766) was opened in the Download Several Links sheet with the folder page's address.

| Check | Result | Evidence |
|---|---|---|
| Files found on the page | PASS | "Found 5 files on 127.0.0.1. Untick the ones you don't want." The subfolder `Extras/` was not included (BA1-folder-page.png, 11:27) |
| File-type switches | PASS | MP4 · 2, DMG · 1, SRT · 1, TXT · 1 (BA1-folder-page.png) |
| Subfolder named after the page | PASS | "In a folder named: Season 01", Save to `/tmp/nxqa-dl/Season 01` (BA1-folder-page.png) |
| Warning in the sheet | PASS | "1 selected link is a program from sites you haven't downloaded from before, over http or from an IP address. Untick the ones you don't trust." (BA1-folder-page.png) |
| Untick SRT and TXT, then Add 3 | PASS | Alert: "Add these programs anyway? Setup.dmg — This is a program or installer, from a site you haven't downloaded from before (127.0.0.1). Programs from unknown sites can harm your Mac. macOS checks each file again when you open it." Buttons: Cancel and Add Anyway (BA2-risk-alert.png, 11:28) |
| Add Anyway → downloads | PASS | All 3 show Completed in G1-all-downloads.png (11:28): two MP4 files (636 KB each) and Setup.dmg (4 KB). Destination `/tmp/nxqa-dl/Season 01` (G2-details-safety.png) |
| Gatekeeper report after the download | PASS | Details › Safety Check for Setup.dmg: "unsigned — Not signed: macOS will block it…" (evidence log; G2-details-safety.png shows the top of the same panel) |
| Details panel for the program | PASS | Source address, final address, referrer (the folder page), HTTP 200, Resumable: No, MIME type application/x-apple-diskimage, and "The server doesn't support ranges; a single connection is used." (G2-details-safety.png) |
| ClamAV scan | NOT TESTED | Nexus scans with ClamAV only when ClamAV is installed (README, "Download safety"). No ClamAV scan was recorded in this round |

## 4. One risky file from ⌘N
| Check | Result | Evidence |
|---|---|---|
| ⌘N with `http://127.0.0.1:8766/…/Setup.dmg` | PASS | "Be careful with this download — The connection isn't encrypted (http), so the file could be changed on the way. The address is a bare IP address, not a named site." A "Trust 127.0.0.1" button is offered (S1-safety-notice.png, 11:48) |
| Download → alert | PASS | "Download this file anyway?" with the same two reasons and "Programs from unknown sites can harm your Mac. macOS checks the file again when you open it." Buttons: Download Anyway and Cancel (S2-safety-alert.png) |
| Cancel | PASS | No download record was added |
| The same sheet offered "Find Videos on This Page" for a file link | FAIL on build 97; fixed in `a538827`; PASS on build 120: no hint and no Find Videos for `Setup.dmg` | S1-safety-notice.png. Covered under criterion B (02_NEW_DOWNLOAD_WORKFLOW.md) |

## 5. Pause → resume → completion (F4)
A direct HTTP download from the throttled server with range support (127.0.0.1:8767): a 40 MB file on 8 connections.

| Check | Result | Evidence |
|---|---|---|
| Download on 8 connections | PASS | The Details panel showed 8 ranges and 8 active connections for a download from this server (F1-details-running.png, 11:51: 26.2 MB of 41.9 MB at 2.3 MB/s) |
| Pause | PASS | Paused at 35.47 MB. The size did not change while paused |
| Resume → completion | PASS | Resumed and completed. 22 range requests in total |
| Integrity | PASS | SHA-256 of the saved file equals the original's |

## 6. Cancel → cleanup (F5)
A direct HTTP download from the slow server (127.0.0.1:8768, 50 KB/s per connection).

| Check | Result | Evidence |
|---|---|---|
| Cancel from the Details panel | PASS | Status Cancelled at 5.87 MB (F2-after-cancel.png, 11:52: "Cancelled", 5.9 MB of 41.9 MB, 14.0%) |
| Partial file removed | PASS | `slow-cancel.bin.nexuspart` was deleted |
| Controls after Cancel | PASS | Resume and Cancel are disabled. Retry stays available; no Retry was recorded (F2-after-cancel.png) |
| Segments text after Cancel | FAIL (cosmetic, new) | The panel says "Segment details appear once the download starts.", but this download had started (F2-after-cancel.png). The text comes from `DownloadDetailView.noSegmentsMessage` |

## 7. Site video: engine pause, resume and cancel (live suite test 4)
Video: YouTube "Big Buck Bunny" (Blender, CC BY), run at 11:17–11:22. The first run was limited to 1 MB/s. The test pauses by cancelling the download task, which is how Nexus's download engine pauses.

| Check | Result | Evidence |
|---|---|---|
| Pause after at least 3 MB | PASS | Paused at 3.92 MB. The engine (yt-dlp) stopped, and the partial file was kept |
| Resume | PASS | The first progress report was 4.78 MB, so the download continued from the partial file |
| Completion | PASS | 59.4 MB. ffprobe: H.264 854×480, 634.6 s |
| Cancel | PASS | A fresh run was cancelled after 4 s, as the test is written. The engine stopped |
| Pause and resume of a site video in the GUI | NOT TESTED | The GUI pause test (section 5) used a direct HTTP file. This engine test covers the site-video path |

## 8. Audio only (F3)
| Check | Result | Evidence |
|---|---|---|
| Audio rows in the picker | PASS (YouTube) | M4A (AAC ~130k) 309 KB, MP3 (best, converted) 456 KB, Opus (original) 252 KB (D2-audio-rows.png) |
| Engine: M4A and MP3 downloads on YouTube, X, Facebook, Dailymotion and Instagram | PASS | All audio-only files verified with ffprobe (live suite test 3; 04_QUALITY_PICKER_ALL_PLATFORMS.md, section 3) |
| Audio-only download through the app (Audio only → M4A → Download) | PASS (build 121) | Sent from Brave: "Me at the zoo.m4a", 309,157 bytes; ffprobe AAC, 19.06 s |
| The same with MP3 (converted) | NOT TESTED | Picking a row other than the first needs keyboard input, which was avoided while the Mac was in use |

## 9. Browser → Nexus → quality → download (F1)
| Check | Result | Evidence |
|---|---|---|
| Chrome: click the page button → Nexus → quality → download | Build 97: stopped at the button (E6-youtube.png). PASS on build 121: "Me at the zoo [240p] (1).mp4", 635,506 bytes; ffprobe H.264 320 × 240 + AAC, 19.06 s | 05_BROWSER_EXTENSION_TESTING.md section 10 |
| Brave | PASS (build 121): Audio only → M4A, "Me at the zoo.m4a", 309,157 bytes; ffprobe AAC | 05, section 10 |
| Firefox (temporary add-on) | PASS (build 121): "Me at the zoo [240p] (2).mp4", 635,506 bytes; ffprobe H.264 + AAC | 05, section 10 |
| Safari | NOT TESTED | Excluded from this QA round |

## 10. Child-process output loss: found by CI, fixed in `52d009d`
`ChildProcess` runs the site tools (yt-dlp, ffmpeg, Deno) and reads what they print.

- **What happened.** CI runs on GitHub's macOS 26 runner (Xcode 26.6, Swift 6.3.3), a busy virtual machine. The old code read the output with DispatchIO. On that runner, DispatchIO delivered nothing within 5 s of a quick child's exit, and a 5-second guard then discarded the output. stdout and stderr came back empty, so the engine's JSON, progress and warnings were lost. Resolver and download-handler tests failed.
- **Effect in the app.** Reading a video could fail, or a finished download could be reported as not saved (CHANGELOG, 1.0.0).
- **Fix.** One thread reads each pipe (`poll` + `read`). Output already in a pipe is always read in full. The guard now only stops waiting for an end-of-file that a straggler holds back. It does so after the pipe is drained and 5 s pass without data.

| Check | Result | Evidence |
|---|---|---|
| Before the fix, on CI | FAIL | Resolver and download-handler tests failed with empty output (evidence log) |
| After the fix, on CI (macOS 26) | PASS | All ChildProcess, resolver and handler tests pass. CI green at `cc1ba66` (run 46266497522) and at `80b0310` (run 46268635908) |
| Local test run with the fix | PASS | Build 109: 694 Swift tests passed, 0 failed (`dist/release/release-report.txt`) |
| Independent review: no output lost | PASS | In a slow-consumer probe, the old code delivered 0 of 1,001 lines and the new code delivered all of them. ThreadSanitizer clean, file descriptors clean, 12,000 fast runs OK |
| Review: a straggler that keeps writing | FAIL (MAJOR) on build 109; fixed in `c6c3465` | It held `run()` with no time limit, and neither Cancel nor the timeout could end it. Now, after the child exits, the pipes are drained for at most 10 s and then abandoned; Cancel and the timeout end `run()`. Tests: "A process outside the group that keeps writing can't hold run()…", "Cancelling after the child exited ends run() within seconds…", "…writes nonstop can't hold run() for long…" |
| Review: minor points | Fixed in `c6c3465`, with tests | The group is killed repeatedly, so a grandchild forked during exit is caught ("A process forked in the child's group while the child exits is killed too"). The last line without a newline reaches the callback before `run()` returns ("The last line, without a newline, …"). Round-2 fixes in progress |
| Journeys on a build with the fix | PASS: three site-video downloads through the GUI on build 121 (section 9). The playlist and folder-page journeys were not re-run | Section 9 |

Notes:
- Since `80b0310`, CI repeats the main test step once when it fails. A few tests have absolute time limits that a slow runner can miss. A real failure fails both times, and the first run's output stays in the log (`.github/workflows/ci.yml`).
- Slow reading is now covered: "A slow callback still gets every line the child wrote when a process outside the group holds the pipes past the limit" (`c6c3465`, `Tests/NexusSiteMediaTests/ChildProcessTests.swift`).

## Findings and observations
| Check | Result | Evidence |
|---|---|---|
| Engine output lost on a busy Mac (found by CI) | PASS on CI after `52d009d` | Section 10 |
| Child-process straggler with no time limit (review) | Fixed in `c6c3465` | Section 10 |
| ⌘N offered "Find Videos on This Page" for a `.dmg` link | Fixed in `a538827`; PASS on build 120 | S1-safety-notice.png; 02_NEW_DOWNLOAD_WORKFLOW.md |
| After Cancel, Segments says "Segment details appear once the download starts." | FAIL (cosmetic, new, not yet filed) | F2-after-cancel.png |

## Open items
**Not re-run on the final build**
- The playlist and folder-page journeys (PASS on build 97). Since then their code changed in `3b254a6` (playlist positions), which has unit and live-suite tests.
- MP3 (converted) through the GUI.

**NOT TESTED**
- ClamAV scan. Reason: it needs ClamAV installed (`brew install clamav`), and no scan was recorded in this round.
- "Trust 127.0.0.1". Reason: the button was not clicked.
- Pause and resume of a site video in the GUI. Reason: the GUI test used a direct HTTP file, and the live suite covered the site-video path.
- Safari. Reason: excluded from this QA round.
- VoiceOver end to end. Reason: not part of this round, and never claimed.

**New finding to file**
- After Cancel, the Details panel says "Segment details appear once the download starts." (see Findings).
