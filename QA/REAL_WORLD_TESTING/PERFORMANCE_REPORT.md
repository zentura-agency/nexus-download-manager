# Performance report

Date: 2026-11-19, Apple silicon MacBook, macOS 27.2.1.

## Multi-connection benchmark (`nexus-bench`, release build, real engine, loopback server)
Every run verified SHA-256 equal to the source. "Peak RSS" is the whole bench process, **including the benchmark's own in-memory copy of the file it serves**, so it overstates the download engine's memory.

### 64 MiB, server limited to 4 MiB/s per connection (typical of real servers)
| connections | seconds | MB/s | peak RSS | CPU % | SHA-256 |
|---:|---:|---:|---:|---:|:---|
| 1 | 16.13 | 4.2 | 87.9 MB | 4 | match |
| 2 | 8.13 | 8.3 | 156.3 MB | 6 | match |
| 4 | 4.08 | 16.5 | 157.3 MB | 10 | match |
| 8 | 2.09 | 32.1 | 158.9 MB | 19 | match |
| 12 | 1.43 | 46.9 | 221.4 MB | 30 | match |
| 16 | 1.13 | 59.2 | 206.7 MB | 36 | match |

Speed scales almost linearly with connections when each connection is limited.

### Unthrottled loopback (shows engine overhead, not a real-world gain)
| size | 1 conn | 2 | 4 | 8 | 12 | 16 |
|---|---:|---:|---:|---:|---:|---:|
| 1 MiB | 7.5 MB/s | — | 8.9 | — | — | 8.9 |
| 256 MiB | 1118 MB/s | 806 | 807 | 819 | 839 | 830 |
| 1 GiB | 1406 MB/s | — | — | 1642 | — | 1658 |

On an unlimited link, extra connections give no benefit (256 MiB is slightly slower), as expected. 1 MiB is dominated by setup cost.

## Live (installed app, real UI)
| Scenario | Result |
|---|---|
| large-96MB.bin, 1 connection (6 MB/s server cap) | 5.4 MB/s shown, as expected |
| large-96MB.bin, default 8 connections | completed in a few seconds, SHA-256 equal |
| 5 concurrent (flaky, noranges, large, 500, 503 from one batch) | all reached the correct final state; UI stayed responsive |

## Not tested
10 and 20 concurrent downloads, a 30-minute soak, disk I/O and socket-leak measurement: **NOT TESTED** in this session.
