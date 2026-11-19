# Build 37 test results

Date: 2026-11-19. Real profiles, real mouse and keyboard. Final installed build: 49 (from the DMG).

## Automated
| Suite | Result |
|---|---|
| Swift (9 targets: core, persistence, networking, file system, engine, media/HLS/DASH, torrent, browser bridge incl. native-messaging end-to-end, UI) | **PASS: 478 / 478** |
| Browser extension (Node) | **PASS: 43 / 43** |
| Release checks (`verify-release.sh`) | **PASS: 26 / 26** |
| Launch smoke test (isolated data folder) | PASS |

Every bug fixed in Build 37 has a regression test. For B22, B23, B25 and B27 the test was also run on the old code and failed there.

## Live
| Test | Result | Evidence |
|---|---|---|
| YouTube (Chrome): no sound effects listed, honest notice (B8/B9) | PASS | 0 items, notice shown |
| YouTube video download | BLOCKED | platform restriction |
| Mux HLS (Chrome, Brave): one entry, button on load, drag, × (B19/B20) | PASS | |
| Page-title file name (B17) | PASS | "hls.js demo.ts" |
| Reddit native video (Chrome) | PASS | funny.mp4, 2,799,727 B, H.264/AAC 360×640, 26.9 s, quarantined; name U6 open |
| Twitch live channel (Chrome) | PASS (correct refusal) | detected, refused as live |
| Vimeo | BLOCKED | `DNS_PROBE_FINISHED_NXDOMAIN` in Chrome on this network |
| Dailymotion | BLOCKED | player and home page stayed blank (did not load) |
| X, Facebook, Instagram | NOT TESTED | |
| Errors 401/404/408/429/500/503, hang (timeout) | PASS | each "Failed" with a reason; batch banner "9 of 13 added, 4 failed" (B16) |
| Bad Content-Length | FAIL → PASS | B22: stuck forever → now ends "Failed" |
| Expired URL | PASS | refused (403) and reported |
| Valid signed URL | PASS | completed |
| Zero-byte file | PASS | completed, 0 B |
| Corrupt media bytes | PASS | saved byte-for-byte; Nexus does not judge contents |
| Disk full (real 20 MB volume) | PASS | "Not enough disk space"; no file written (U4 wording) |
| Permission denied / protected folder / missing folder | PASS (automated) | |
| 15 simultaneous downloads, 35 min sampled | PASS (stability) | no crash or leak; files not completed (see PERFORMANCE_REPORT) |
| Raise limit live (B24), fair share (B27), keep awake (B26) | PASS | |
| Folder picker in front of pop-up (U3) | PASS | |
| Reinstall during active downloads, then auto-resume | PASS | builds 44–47 |
| Install from DMG; history kept (27 downloads, 306 events); integrity ok; native host signed | PASS | |
| Smoke test on the DMG build (Chrome capture, SHA-256) | PASS | data (2).7z |
| Interrupted HLS/DASH, crash recovery (kill -9) | NOT TESTED live | |
| Light mode of every pop-up, keyboard, VoiceOver | NOT TESTED | |
