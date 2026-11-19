# Final acceptance report (Build 50 cycle)

**Decision: READY WITH DOCUMENTED LIMITATIONS** (local and direct use). Not ready for public distribution, because it is not Developer ID signed and not notarized.

| | |
|---|---|
| Version / build | 1.0.0, build 65 |
| DMG | `/Users/joysarkar/Nexus Donwload Manager/dist/release/NexusDownloadManager.dmg` |
| Size | 13,254,526 bytes (13 MB) |
| SHA-256 | `d5a0f306c7a3e6d1eccf2f9f3a85a2e88d5a08379c78e756f5c5ce46bc5ae704` |
| Signing | ad-hoc with Hardened Runtime; **not Developer ID signed, not notarized** |
| Backups | apps builds 49, 52 … 64 in `dist/backups/`; build 49 DMG in `dist/backups/release-build49/` |
| Tests | Swift **492/492**, extension **48/48**, release checks **26/26**, launch smoke test passed |
| Install | from the DMG; launches; app and native-host signatures valid; arm64; 39 downloads and 129 activity entries kept; integrity ok |
| Final real download | Chrome → `~/Downloads/Archives/data.7z`, SHA-256 `8f7a5dd2…1d07` equal to the original, quarantined, no Chrome copy |
| Settings | restored and persisted: folder ~/Downloads (the default), simultaneous 4, Main Queue 4, speed limit off, theme System; `~/Downloads/Nexus-QA` kept |

## Acceptance criteria
| # | Criterion | Result |
|---|---|---|
| 1 | Recent Activity live | PASS |
| 2 | U2 live | PASS (found and fixed B30) |
| 3 | U6 live | PASS on a Reddit-structured page; live reddit.com BLOCKED (DNS) |
| 4 | 15 old QA downloads removed | PASS (see B28) |
| 5 | Crash recovery | PASS (8/8 SHA-256) |
| 6 | Direct recovery | PASS for crash/restart/limit change; network unplug NOT TESTED |
| 7 | HLS recovery | PASS (identical to reference) |
| 8 | DASH recovery | PASS (same size, tracks and duration; timestamps differ) |
| 9 | X / Facebook / Instagram | X PASS; Facebook and Instagram detected but not downloadable (no file or standard stream) |
| 10 | Four-browser regression | Chrome PASS, Brave PASS, Firefox PASS, Safari BLOCKED (unsigned extension off after quit) |
| 11 | Light / dark | PASS for main screens; some pop-ups light NOT TESTED |
| 12 | Keyboard | list PASS; Tab through dialogs NOT TESTED |
| 13 | VoiceOver | BLOCKED (needs AppleScript control of VoiceOver) |
| 14 | 15-download stress | PASS: 15/15 done, 15/15 SHA-256 equal |
| 15 | Download-list layout | PASS at default size |
| 16 | Settings restored | PASS |
| 17 | No user data lost | PASS. One earlier incident: all list entries removed by B28 (files kept); fixed |
| 18 | Automated tests | PASS |
| 19 | DMG installs and launches | PASS |
| 20 | Final download SHA-256 | PASS |
