# Streaming platform test results

Date: 2026-11-19. Real browser profiles, real mouse and keyboard, real Nexus install in `/Applications`. Builds 30–35 (fixes between runs are listed in BUG_TRACKER.md).

Legend: PASSED · FAILED · BLOCKED · NOT TESTED · NOT APPLICABLE. A detection-only result is **never** counted as a download.

## Summary

| Platform / stream | Browser | Media type | Detected | Downloaded | Verified |
|---|---|---|---|---|---|
| YouTube: Big Buck Bunny (Blender, CC-BY) | Chrome 157 | YouTube UMP (proprietary, signed, MediaSource) | Only interface sounds (B8) → after fix: honest notice (B9) | **BLOCKED**: platform restriction | NOT APPLICABLE |
| Internet Archive: `BigBuckBunny_124` | Brave 158 | Direct MP4 in a shadow-DOM player | PASSED (after B10–B12) | PASSED | PASSED: MD5 and SHA-1 equal to the Archive's published checksums |
| DASH-IF reference player + Akamai `bbb_30fps.mpd` | Firefox 160 | MPEG-DASH, separate video and audio | PASSED (after B13, B14) | PASSED (270p) | PASSED: H.264 + HE-AAC, 480×270, 634.6 s, quarantined, no Firefox copy |
| hls.js demo + Mux `x36xhzz.m3u8` | Brave 158 | HLS VOD master (5 variants) | PASSED | PASSED (288p) | PASSED: SHA-256 equal to an independent concatenation of all 64 segments |
| Local QA site (`127.0.0.1:8766`) | Safari 27.2 | Direct m4a, wav, pdf | PASSED | PASSED | PASSED: SHA-256 equal |
| Local QA site HLS and DASH | Chrome, Firefox | HLS master, DASH | PASSED | PASSED | PASSED (earlier session; see TEST_RESULTS) |

## Per-platform detail

### YouTube (Chrome, real profile)
| Test | Result |
|---|---|
| Website opened | PASSED (build 30); later re-open BLOCKED by the local network (YouTube resolves only to IPv6 here, and there is no IPv6 route; curl exit 6) |
| Video playback | PASSED |
| Media detection | FAILED on build 30 (4 UI sound effects listed: B8). Fix verified by unit tests; live re-check BLOCKED by the network issue above |
| Media metadata | NOT APPLICABLE (no downloadable media is exposed) |
| Format selection | NOT APPLICABLE |
| Download action | BLOCKED: platform restriction (signed, IP-bound `application/vnd.yt-ump` POST stream). Nexus does not circumvent it |
| Download completed | BLOCKED |
| Integrity / playback | NOT APPLICABLE |
| Error handling / messaging | PASSED (build 32): popup shows "YouTube streams video in its own protected format, so Nexus can't download it. Use YouTube's own Download button where your account offers it." |
| Browser duplicate prevention | NOT APPLICABLE |

### Internet Archive (Brave, real profile)
| Test | Result |
|---|---|
| Website opened / playback | PASSED |
| Media detection | FAILED → PASSED: listed 3× (B10), in-page button missing (B12), Download button clipped (B11). All verified fixed on build 33 |
| Media metadata | PASSED: "Original file (MP4)", 61.9 MB. Resolution and codecs show "—" because the page exposes none (not invented) |
| Download completed | PASSED: 61,878,609 bytes, 24 s |
| Integrity | PASSED: MD5 `aa031fc2…2e4f`, SHA-1 `3bdcef85…996a`, both equal to archive.org metadata |
| Playback check | PASSED (metadata): H.264 + AAC, 640×360, 596.5 s, 2 channels |
| Duplicate prevention | PASSED: no Brave copy |
| Media table layout | FAILED: horizontal scroller (B4); fixed-width columns in build 34, not visually re-checked |

### DASH-IF reference player (Firefox, real profile)
| Test | Result |
|---|---|
| Playback | PASSED (3840×2160, 30 fps) |
| Media detection | FAILED (segments listed: B13) → FAILED (manifest dropped: B14, my own regression) → PASSED (build 35: one "DASH bbb_30fps.mpd" item) |
| Metadata / format selection | PASSED: 10 representations from 2160p (14,998 kbps, about 1.19 GB) down to 270p, with codecs |
| Download | PASSED: 270p in 18 s, 52.4 MB (the estimate of 65.6 MB is an upper bound) |
| Output | PASSED: one MP4 with video and audio, 634.6 s duration |
| Display | FAILED (cosmetic): numbers shown as "3,840×2,1…" and "14,998 k…" (B15, fixed in source, unit tested; in the final build) |

### hls.js + Mux (Brave, real profile)
| Test | Result |
|---|---|
| Detection | PASSED: master `x36xhzz.m3u8` plus 2 variant playlists listed |
| Metadata | PASSED: 1080p, 720p, 480p, 288p, 184p with bitrates and codecs exactly as in the playlist |
| Download | PASSED: 288p in 9 s, 39,392,016 bytes |
| Integrity | PASSED: SHA-256 `cb796a64…a8c1` equal to an independent `curl` concatenation of all 64 segments |

## Platforms not tested
Vimeo, Dailymotion, Twitch: NOT TESTED (time). Expectation from the architecture: they deliver HLS or DASH through MediaSource, often with signed or expiring URLs, so they may work like the Mux and DASH-IF cases. That is untested and not claimed.
