# Performance report (Build 37)

Date: 2026-11-19. Apple silicon MacBook, macOS 27.2.1. Installed app, real UI.

## Multi-connection benchmark (`nexus-bench`, unchanged since Build 36)
Against a server limited to 4 MiB/s per connection, 64 MiB: 1 → 4.2 MB/s, 2 → 8.3, 4 → 16.5, 8 → 32.1, 12 → 46.9, 16 → 59.2. SHA-256 matched on every run. Over unthrottled loopback, extra connections give no gain, as expected.

## Sustained run: 15 simultaneous downloads
Setup: 15 × 100 MB from the local server, each throttled. The Main Queue and Settings were both set to 15 at a time.

| Window | Samples (every 30 s) | CPU avg / max | Memory (RSS) | Open files | Threads |
|---|---|---|---|---|---|
| 21:59–22:10 (build 43–44) | 23 | 15.4 % / 38.2 % | 212 → 169 MB (max 222) | 150 → 174 | 13 |
| 22:57–23:21 (builds 45–47) | 47 | 11.7 % / 30.8 % | 143 → 225 MB (min 143, max 225) | 161 → 139 (max 180) | max 17 |

- **Total: about 35 minutes of sampled downloading over 1 h 22 min of wall time.** The gap between 22:10 and 22:51 is the Mac sleeping, which led to fix B26.
- **No crashes. No steady growth** in memory, open files or threads; memory moved with active transfers, and open files went down again.
- **Reinstalls during the run:** builds 44–47 were installed while the downloads ran, and each relaunch resumed them (the auto-resume path).
- **Bugs found by this run:**
  - B24: the limit was raised but stayed at 4.
  - B25: a new download's size check waited forever.
  - B26: the Mac slept during downloads.
  - B27: late downloads stayed at 0 %.
- **Not completed:** the throttle was set too low (about 53 KB/s per download), so the 15 files did not finish within the session (about 40 % done). They were paused, so **integrity was not verified for these 15 files**. Integrity under load was verified in automated tests (B27 test: two files, SHA-256) and in earlier live runs.

## Not tested
20 simultaneous downloads, disk I/O measurement, and extension CPU overhead on heavy pages.
