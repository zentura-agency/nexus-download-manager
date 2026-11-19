# Test results — real-world testing (in progress)

Environment: MacBook (Apple silicon), macOS 27.2.1, Nexus 1.0.0 builds 26→28 from `/Applications`, real user data folder (`~/Library/Application Support/NexusDownloadManager`), download folder `~/Downloads/Nexus-QA` (organize by category on). Test site: local server `127.0.0.1:8766` serving controlled files (no internet downloads).

Control method: visible desktop interaction — real mouse movement and clicks (CGEvent) and real key presses (System Events), with Accessibility granted to Visual Studio Code by the user; screenshots via Screen Recording. Real browser profiles: Chrome profile "Joy", Firefox default profile. No temporary profiles.

Outcome: PASS · FAIL · BLOCKED · NOT TESTED.

## Browser integration

| ID | Browser | Test | Result | Evidence |
|---|---|---|---|---|
| C1 | Chrome 157 | Load extension (Developer mode → Load unpacked from the installed app) | PASS | ID `nmnhkajmgppenbhgoeaggdecmedfajkg`, v1.0.0, service worker active; other extensions untouched |
| C2 | Chrome | Native messaging to installed Nexus | PASS | Toolbar popup "Connected · v1.0" |
| C3 | Chrome | Extension details: permissions | PASS | Downloads, native messaging, site access "On all sites", Incognito off |
| C4 | Chrome | Capture with Download File Info pop-up (full-screen window) | FAIL → PASS | B1 found on build 26; passes on build 27 |
| C5 | Chrome | Cancel in pop-up starts nothing | PASS | DB rows 10/10, no file |
| C6 | Chrome | No duplicate copy in Chrome's download folder | PASS | for all captured types |
| F1 | Firefox 160.0.1 | Load temporary add-on from the installed app | PASS | ID `nexus-download-manager@nexusdm.app`, background running |
| F2 | Firefox | Capture + pop-up + rename policy | PASS | `archive (1).zip` byte-identical, no Firefox duplicate |
| F3 | Firefox | In-page video button and media list | PASS | HLS, DASH, video, 2 audio listed |
| F4 | Firefox | DASH download (separate tracks → muxed MP4) | PASS | `show [360p].mp4`: 1 video + 1 audio track, 5.0 s |
| F5 | Firefox | Persistence across Firefox restart | BLOCKED | Temporary add-ons are removed on restart; permanent install needs a Mozilla-signed build |
| S1 | Safari 27.2 | Extension registered with macOS | PASS | `pluginkit` lists `com.nexusdm.NexusDownloadManager.SafariExtension` |
| S2 | Safari | Enable unsigned extensions | PASS | user authenticated the macOS prompt themselves |
| S3 | Safari | Enable extension; site access | PASS | enabled in Settings → Extensions; access granted "Always Allow on This Website" (127.0.0.1 only, not every site) |
| S4 | Safari | Toolbar popup | PASS | "Connected · v1.0"; media list: chime.wav, song.m4a, clip.mp4 (no HLS/DASH — Safari has no webRequest) |
| S5 | Safari | Popup → Download (song.m4a) | PASS | Download File Info pop-up, 16 KB / resumable / audio/mp4 / Music; `song (1).m4a` SHA-256 equal, quarantine set |
| S6 | Safari | Context menu "Download with Nexus" (report.pdf) | PASS | `report (1).pdf` identical, quarantine, no Safari copy |
| S7 | Safari | In-page "Download this audio" (chime.wav) | PASS | overlay lists this player's file first; `chime (1).wav` identical |
| S8 | Safari | "Download all links" | PASS | batch pop-up asks first (18 file links); Cancel added nothing (DB rows 28 → 28). First attempt clicked before the popup had opened (harness timing) |
| S9 | Safari | Persistence across Safari restart | BLOCKED | Safari disables unsigned extensions on quit; needs a Developer ID-signed build |
| R1 | Brave 158 | Load unpacked from installed app (real profile, full-screen) | PASS | ID `nmnhkajmgppenbhgoeaggdecmedfajkg`; existing Picture-in-Picture extension untouched |
| R2 | Brave | Toolbar popup | PASS | "Connected · v1.0"; 5 media incl. HLS 188 B and DASH 612 B, with sizes |
| R3 | Brave | Capture (data.7z) over full-screen window | PASS | pop-up on top of full-screen Brave; `data (1).7z` identical |
| R4 | Brave | No browser Save As / duplicate | FAIL → PASS | B7 found on build 28; build 30: data.rar captured, no Save As sheet, identical file, no Brave copy |

## Download types (real Chrome profile)

Every file: SHA-256 equal to the source, `com.apple.quarantine` set, saved under the expected category folder, no browser duplicate.

| Path | Types | Result |
|---|---|---|
| Automatic capture (link click) | zip, 7z, rar, dmg, pkg, iso, exe, docx, xlsx, pptx | PASS (10/10) |
| Context menu "Download with Nexus" | pdf, png, jpg, webp*, txt, csv, json | PASS (7/7) |
| Context menu → media pop-up | mp4, webm*, mov, mkv*, m4a, mp3*, wav | PASS (7/7) |
| In-page overlay → HLS master → 360p | HLS segmented | PASS — output byte-identical to segments concatenated |

\* Test-fixture notes: macOS cannot encode WebP, WebM or MP3, so those files are signature-correct stubs; integrity and handling are tested, playback is not.

Categories observed: Archives (zip, 7z, rar, iso), Programs (dmg, pkg, exe), Documents (docx, xlsx, pptx, pdf, txt, csv), Videos (mp4, webm, mov, mkv, HLS, DASH), Music (m4a, mp3, wav), Others (png, jpg, webp, json — the product has no Images category).

## Media

| ID | Test | Result |
|---|---|---|
| M1 | Overlay button on video (Chrome, Firefox) | PASS |
| M2 | Overlay lists page media after > 30 s idle (Chrome) | FAIL → PASS (B5, build 28) |
| M3 | HLS master shows variants (720p/360p with resolution, bitrate, codecs, size) | PASS |
| M4 | Direct media pop-up shows size | FAIL → PASS (B3, build 28) |
| M5 | Media table fits the panel | PARTIAL (B4 follow-up pending install) |

## Not yet tested in this session
Multi-connection matrix (1–16) and pause/resume/restart through the Nexus UI, error endpoints, light/dark visual pass of every screen, performance with 5/10 simultaneous downloads, Safari (pending user authentication), Brave. Engine-level coverage for these exists in the automated suites (455 tests) and earlier loopback benchmarks; they will be marked here only after live runs.

## Database and security spot checks (build 30, live data)
| Check | Result |
|---|---|
| `PRAGMA integrity_check` on the real database (read-only) | PASS — `ok`, journal mode WAL |
| IPC socket permissions | PASS — folder `drwx------`, socket `srw-------`, owner only |
| Quarantine attribute on every Nexus download tested | PASS — `0081;…;Nexus Download Manager;<UUID>` |
| Data kept across reinstall (builds 26→30) | PASS — history, settings and download folder kept |
