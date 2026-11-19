# Build 50 HLS/DASH recovery report

| Test | Result | Evidence |
|---|---|---|
| HLS (Mux x36xhzz, 288p, 64 segments, Chrome) killed after 28 segments | PASS | 28 segment files kept, none partial; relaunch finished in 24 s using the saved segments; output SHA-256 `cb796a64…` **equal** to an independent `curl` concatenation of all 64 segments; temp folder removed |
| DASH (DASH-IF / Akamai bbb_30fps, 270p, separate video and audio, Chrome) killed mid-way | PASS (with note) | 73 segment files + init kept, 2 `.part` discarded; relaunch finished in 43 s; output 52,394,212 bytes = same size as the uninterrupted Build 37 download; H.264 + HE-AAC, 634.6 s, 270p; 20 differing bytes are MP4 timestamps written by the muxer, so a checksum comparison isn't possible |
| B33: speed limit applies to streams | PASS (found here: the HLS download first ignored the 1 MB/s limit) |
| Live HLS (Twitch) | refused with a clear message (by design) |
| DRM | not used (by design) |
