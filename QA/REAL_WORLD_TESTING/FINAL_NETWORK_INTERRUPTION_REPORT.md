# Final network interruption report

**Objective:** Find out what Nexus does when the Mac loses its network in the middle of a download.
**Environment:** Build 70 (1.0.0), commits 43bdee6…f9f97ad; macOS 27.2.1, Apple silicon; 2026-11-20. Wi-Fi (en0) was the Mac's only network interface and was switched off with the user's permission (`networksetup -setairportpower en0 off`). It was confirmed offline each time (`en0 inactive`, curl → 000). A temporary 300 KB/s speed limit kept the downloads running; it was reset to 0 afterwards.

## Bugs found before the live test (code audit; each confirmed by an independent reviewer)
| ID | Defect | Fix | Regression test |
|---|---|---|---|
| N1 | While offline, a failed HLS/DASH piece used up its retries (about 3 quick attempts), and then the whole download failed | Retries pause while the network is down (`MediaThrottle.waitWhileOffline`) | HLSDownloadHandlerTests "N1": 1.5 s outage, 1,000 injected failures. Fails on the old code |
| N2 | A network error while offline marked the download **Failed**, so the user had to retry by hand | Goes back to the queue with the note "Waiting for the network…"; progress kept | covered by N4 |
| N3 | The first size check spent its retries while offline | Waits for the network | (code) |
| N4 | While offline, each queued download started and failed in turn | Nothing starts while offline; `networkRestored()` restarts the queue | QueueAndSchedulerTests "N4". Fails on the old code |

## Live results (build 67+)
| Scenario | Expected | Actual | Status |
|---|---|---|---|
| Large direct file (archive.org BBB MP4, 61.9 MB), 40 s outage | stays Downloading, resumes, intact | at 02:26:14 macOS reported the network down. The file went from 56.6 MB to completion 30 s after Wi-Fi came back. MD5 `aa031fc2…2e4f` = archive.org's published value | PASS |
| HLS (Mux 288p), same outage | pieces wait; download continues | the log shows 8 piece retries, all "retry 1", none failed. Completed; SHA-256 `cb796a64…` = independent reference | PASS |
| DASH (Akamai 270p), 40 s outage | waits; continues | 37 pieces before the outage, no new pieces while offline, continued at once after (37 → 152 …). Completed: 52,394,212 bytes = uninterrupted reference size; H.264 + HE-AAC, 634.6 s | PASS |
| New download added **while offline** | waits in the queue | status `queued` for the whole outage, started when the network returned; file identical (cmp) to the reference | PASS |
| Small direct file (6.8 MB) | — | finished just before the first outage took effect (macOS needed about 13 s to switch Wi-Fi off); identical to the reference | PASS (not interrupted) |
| Server without Range support (restart from 0) | restarts safely | Build 36 live + B22 test | PASS (earlier) |
| Database after the outages | ok | `PRAGMA integrity_check` = ok | PASS |

No crash, freeze, duplicate file or leftover `.nexuspart` file was seen.
