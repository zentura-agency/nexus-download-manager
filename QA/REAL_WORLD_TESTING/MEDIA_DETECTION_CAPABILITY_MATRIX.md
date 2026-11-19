# Media detection capability matrix (Build 37)

Columns:
- **Detected**: Nexus lists it.
- **Downloadable**: Nexus can save it.
- **Download tested**: a real file was downloaded and verified.

Statuses: PASS · FAIL · BLOCKED · NOT TESTED · N/A.

## Detection signals

| Signal | Chrome / Brave | Firefox | Safari | Notes |
|---|---|---|---|---|
| Response MIME type (`video/*`, `audio/*`, HLS, DASH) | yes | yes | no (no webRequest) | |
| `Content-Disposition` file name | yes | yes | no | new in Build 37 |
| URL extension | yes | yes | yes | |
| `<video>`/`<audio>`/`<source>` in the page | yes | yes | yes | |
| … inside open shadow roots | yes | yes | yes | B12 |
| … inside embedded frames (`all_frames`) | yes | yes | yes | new in Build 37; not tested live |
| Resource Timing entries (already-loaded manifests) | yes | yes | yes | Safari's only view of script-loaded HLS/DASH; URL extension needed |
| HLS playlist content (all qualities vs one quality) | yes | yes | yes (when listed) | B20 |
| Segments (`.ts`, `.m4s`, `video/mp2t`, `iso.segment`, fetch/XHR media) | filtered | filtered | filtered | never offered as videos |
| Ad / measurement hosts | filtered | filtered | filtered | host list in policy.js |
| UI sounds under 32 KB, network-only | filtered | filtered | filtered | B8 (manifests excluded: B14) |
| DRM: HLS `EXT-X-KEY` ≠ NONE, DASH `ContentProtection` | refused with explanation | same | same | never decrypted |

## Media types

| Type | Detected | Downloadable | Download tested |
|---|---|---|---|
| MP4 | PASS | PASS | PASS (local; archive.org MD5 and SHA-1 matched) |
| WebM, MOV, MKV, M4A, MP3, WAV | PASS | PASS | PASS (local, SHA-256) |
| AVI, MPEG/MPG, M4V, 3GP, FLV, FLAC, AAC, OGG | PASS (unit tests) | PASS | NOT TESTED live |
| HLS VOD, all qualities (master) | PASS | PASS | PASS (Mux 288p: SHA-256 equal to an independent segment concatenation) |
| HLS single-quality playlist | PASS | PASS | PASS (user's own download "hls.js demo.ts", 177 MB) |
| HLS live (no ENDLIST) | detected | refused (clear message) | N/A |
| HLS encrypted (AES-128, SAMPLE-AES, FairPlay) | detected | refused (DRM rule) | N/A |
| DASH (SegmentTemplate, separate audio and video) | PASS | PASS | PASS (DASH-IF/Akamai 270p: H.264 + HE-AAC, 634.6 s) |
| DASH with ContentProtection | detected | refused | N/A |
| Extensionless media (MIME only) | PASS (unit tests; `detect.html`) | PASS | NOT TESTED live |
| MediaSource `blob:` without a manifest (YouTube) | flagged | **no**: no file or standard manifest exists | BLOCKED (platform) |
| Documents and archives | PASS | PASS | PASS (earlier builds, SHA-256) |
| Zero-byte file | — | PASS | PASS (completed, 0 bytes) |
| Corrupt media bytes | — | PASS (saved as served) | PASS; Nexus does not judge file contents |
