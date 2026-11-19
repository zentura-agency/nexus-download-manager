# Build 50 test results

Date: 2026-11-20. Builds 52 → 65 installed during testing; release build listed in FINAL_ACCEPTANCE_REPORT.md. Real mouse and keyboard on the user's Mac, real browser profiles. Statuses: PASS · FAIL · BLOCKED · NOT TESTED · N/A.

## Automated
| Suite | Result |
|---|---|
| Swift (all 9 targets) | PASS (count in FINAL_ACCEPTANCE_REPORT) |
| Extension (Node) | PASS 48/48 |
| Release checks | see FINAL_ACCEPTANCE_REPORT |

## Build 52 features, live
| Test | Result | Evidence |
|---|---|---|
| Recent Activity: click, ⌘-click, ⇧-click range | PASS | screenshots; "Remove Selected (4)" |
| Remove Selected | PASS | activity 46 → 42; downloads 6 → 6; files 57 → 57; integrity ok |
| Right-click "Remove from Recent Activity" | PASS | only entry 349 removed |
| Clear All → Cancel | PASS | 41 → 41 |
| Clear All → Clear All | PASS | 41 → 0; downloads and files unchanged |
| U2: Settings / queue 15/15, 15/4, 4/15, 4/4 | PASS (after B30) | active = 8, 4, 4, 4 |
| U2: explanation text | PASS | "Downloads actually run 4 at a time: the 'Main Queue' queue allows 4…" |
| U2: persistence after restart | PASS | |
| U6: post title on a feed (tab "funny") | PASS | `Buster gets busted.mp4`, SHA-256 equal (Chrome, Firefox) |
| U6: Bengali + `/ \ : * ? " < > \|` title | PASS (after B32) | |
| U6: live reddit.com | BLOCKED | `www.redditstatic.com` → ERR_NAME_NOT_RESOLVED (network); B31 found there first |
| U6: duplicate name | PASS | `Buster gets busted (1).mp4` |
| U6: extension popup list uses the tab title | Documented limitation | the popup has no post context |

## Recovery
See BUILD_50_CRASH_RECOVERY_REPORT.md and BUILD_50_HLS_DASH_RECOVERY_REPORT.md.

## Stress
See BUILD_50_STRESS_TEST_REPORT.md: 15/15 completed, 15/15 SHA-256 equal.

## Other
| Test | Result |
|---|---|
| Removing the 15 old test downloads (approved) | PASS: removed through the app; all 28 were gone before this session's actions started (B28, see bug tracker) |
| Light mode: Download File pop-up, main window | PASS |
| Dark mode | PASS (all screenshots this session) |
| Keyboard: list arrows, ⇧↓ multi-select | PASS |
| Keyboard: Tab through Settings, dialogs | NOT TESTED |
| VoiceOver | BLOCKED: VoiceOver started, but reading its output needs "Allow VoiceOver to be controlled with AppleScript", not enabled; VO keyboard commands were taken by Mission Control |
| Download list layout at default size | PASS: no sideways scroller |
| Minimum window size, display scaling | NOT TESTED |
| Settings restored and persisted after restart | PASS: folder ~/Downloads, simultaneous 4, Main Queue 4, speed limit off, theme System |
