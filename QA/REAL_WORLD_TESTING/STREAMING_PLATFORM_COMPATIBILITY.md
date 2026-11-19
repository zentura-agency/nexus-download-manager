# Streaming platform compatibility (Build 37)

Nexus downloads only what the browser itself receives: a direct file, a standard HLS playlist or a standard DASH manifest. It does not imitate a site's player, break signed URLs, decrypt DRM or use private APIs.

| Platform | Reachable here | Delivery observed | Detected | Downloadable | Download tested |
|---|---|---|---|---|---|
| YouTube | yes over IPv4 (IPv6 fails on this network) | `application/vnd.yt-ump` POSTs (proprietary, signed, IP-bound) into MediaSource | page notice only (B9); sound effects no longer listed (B8) | **no** (platform restriction) | BLOCKED. B8 re-check after the fix not done live (screen locked) |
| Internet Archive | yes | direct MP4/OGV, `/serve/` link to mirror hosts | PASS | PASS | PASS (MD5/SHA-1 match the Archive's checksums) |
| DASH-IF reference player (Akamai) | yes | DASH, SegmentTemplate | PASS | PASS | PASS |
| hls.js demo (Mux) | yes | HLS master with 5 qualities | PASS (one entry, B20) | PASS | PASS (SHA-256 vs independent concatenation) |
| Vimeo | curl 200, but Chrome: DNS_PROBE_FINISHED_NXDOMAIN | — | BLOCKED | BLOCKED | BLOCKED |
| Dailymotion | page stayed blank in Chrome | — | BLOCKED | BLOCKED | BLOCKED |
| Twitch | yes | live HLS (usher.ttvnw.net) | PASS | refused: live (U5 message) | N/A (live); VOD NOT TESTED |
| Reddit | yes | direct MP4 files (packaged-media.redd.it), 3 renditions | PASS | PASS | PASS (2.8 MB, H.264/AAC, 26.9 s); named after the tab (U6) |
| X / Twitter | yes (200) | not inspected | NOT TESTED | NOT TESTED | NOT TESTED |
| Facebook / Instagram | yes (200) | not inspected; mostly sign-in only | NOT TESTED | NOT TESTED | NOT TESTED |

**Why the platforms were not tested:** the user was using the screen earlier, then the Mac locked during the 30-minute run. No support is claimed for any untested platform.

**What to expect, untested:** sites that serve unencrypted HLS or DASH (often Vimeo, Dailymotion, Twitch VOD, Reddit) are likely to work the same way as the Mux and DASH-IF cases. Signed or expiring URLs work only while they are valid. DRM-protected content is refused with an explanation.
