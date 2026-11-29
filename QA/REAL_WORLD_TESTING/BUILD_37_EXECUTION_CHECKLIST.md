# Build 37 execution checklist

Status values: DONE · IN PROGRESS · TODO · BLOCKED (with reason).

| # | Item | Status | Notes |
|---|---|---|---|
| 1 | Inspect build 36, QA reports, parsers, git state | DONE | HLS/DASH parsers already cover byte-ranges, discontinuities, EXT-X-MAP, SegmentTemplate/Timeline/List/Base, Periods, BaseURL, DRM refusal |
| 2 | Media detection: Content-Disposition, more MIME/extension types | DONE (c917d2e) | avi, mpeg/mpg, m4v, 3gp, flv; filename*= and filename= |
| 3 | Segment classification (.ts/.m4s/iso.segment) never offered | DONE | |
| 4 | Ad/measurement host filter | DONE | host list in policy.js |
| 5 | Embedded players (iframes): `all_frames` | DONE | top frame alone answers "Download all links"; title from top frame only |
| 6 | Resource-timing discovery (incl. Safari HLS/DASH by URL) | DONE | extensionless manifests stay invisible to Safari (no MIME in resource entries) |
| 7 | Popup: page title/domain, Download all media with exact summary | DONE | |
| 8 | U1 download list sideways scroller | DONE | all columns fit (seen live, 23:02) |
| 9 | Extension tests | DONE | 39/39 |
| 10 | UI tests | DONE | 87/87 |
| 11 | Candidate build installed | DONE | build 38 (build 36 backed up) |
| 12 | QA server: expiring URL, bad Content-Length, zero-byte, extensionless media, rate limit | DONE | `detect.html`, `embed.html` test pages |
| 13 | Live tests | DONE | see BUILD_37_TEST_RESULTS |
| 14 | Live: YouTube B8 re-check | DONE | 0 items, notice shown |
| 15 | Live: other platforms | PARTIAL | Reddit PASS, Twitch live refused correctly, Vimeo and Dailymotion BLOCKED, X/Facebook/Instagram NOT TESTED |
| 16 | Live: B4/B15 visual, B16 banner | DONE | quality window seen with plain numbers and no scroller; B16 banner "9 of 13" |
| 17 | Live: load and error cases | MOSTLY DONE | crash recovery and interrupted HLS/DASH NOT TESTED live |
| 18 | Release build, DMG, install from DMG, smoke test | DONE | build 49 |
| 19 | Reports | DONE | |

## Incident during this session (recorded for transparency)
At 21:01–21:04 two HLS downloads were added and completed, and at 21:05:13–21:06:46 all 48 download list entries were removed in three bursts through the app. The QA harness sent no clicks or keystrokes during that time; it was building and running network checks. Downloaded files on disk are intact; `PRAGMA integrity_check` = ok; `download_history` keeps all 193 events. Screen control was paused at that point.
