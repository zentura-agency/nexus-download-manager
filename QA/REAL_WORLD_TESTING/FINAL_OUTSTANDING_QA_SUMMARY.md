# Final outstanding QA summary

Date: 2026-11-20. Final build **71** (1.0.0), installed from the DMG. VoiceOver was excluded as requested.

## Release
| | |
|---|---|
| DMG | `/Users/joysarkar/Nexus Donwload Manager/dist/release/NexusDownloadManager.dmg` |
| Size | 13,280,564 bytes |
| SHA-256 | `706541fdc7d828d17465196c9911b51e8d9ea183a71e6da76050a2c1cedb2fbf` |
| Previous release (build 65) | kept: `dist/backups/release-build50-b65/` (SHA-256 `d5a0f306…`) |
| Signing | ad-hoc with Hardened Runtime; **not Developer ID signed, not notarized** |
| Tests | Swift **498/498**, extension **49/49**, release checks **26/26**, launch smoke test |
| Install | app and native-helper signatures valid; 49 downloads and 160 activity entries kept; integrity ok; settings unchanged (folder ~/Downloads, 4/4, no speed limit, theme System) |
| Final real download | Chrome → `~/Downloads/Programs/disk.dmg` (new record), SHA-256 equal to the original, quarantined, no browser copy |

## Status by area
| Area | PASS | FAIL (open) | BLOCKED | NOT TESTED |
|---|---|---|---|---|
| Network interruption | 7 | 0 | 0 | 0 |
| Keyboard | 9 | 1 (K5) | 0 | 1 (Full Keyboard Access on) |
| Minimum window | 7 | 0 | 0 | 0 (1 partial: Details panel open at 900 pt) |
| Light mode | 11 (+2 fixed) | 0 | 1 (Safari) | 1 (⌘N dialog) |
| Safari | 1 | 0 | 2 (persistence, live re-run) | 0 |

## Bugs found and fixed in this round (all with tests unless noted, all built and installed)
- **N1** HLS/DASH failed while offline.
- **N2** offline errors marked downloads Failed.
- **N3** the start probe spent its retries while offline.
- **N4** queued downloads cascaded into failures while offline.
- **K1** Recent Activity mouse-only.
- **K2** queue rename/delete mouse-only.
- **K3** schedule deleted with no confirmation (no test).
- **K4** pop-ups lost the keyboard to the main window (root cause in `AppDelegate.route`).
- **L1** status unreadable on a selected row.
- **L2** popup green/red below WCAG AA.
- **W1** torrent columns too wide.
- **W2** statistics grid.
- **W3** download list scrolled sideways at the minimum window.

## Open
- **K5** (pop-up from a browser capture doesn't take the keyboard; one click needed).
- **Safari persistence:** needs a signing identity with a Team ID; none is configured on this Mac.

## Temporary changes, all restored
- **Wi-Fi:** on.
- **Speed limit:** 0.
- **macOS appearance:** Dark.
- **Nexus theme:** System.
- **Main window:** 1240 × 780.
- **Safari "Allow unsigned extensions":** left off (not changed).
