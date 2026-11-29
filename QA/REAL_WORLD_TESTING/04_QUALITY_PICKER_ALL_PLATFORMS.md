# 04 — Quality picker on all platforms

**Date:** 2026-11-29
**Objective:** Check that the quality picker lists the right video and audio choices on YouTube, Dailymotion, Facebook, Instagram and X, and that each download matches its row, measured with ffprobe. Also check playlists, channels and pages on other sites.
**Builds covered:**
- 1.0.0 build 97 (commit `8c2374e`): GUI pickers (11:25–11:55) and the live engine suite (11:17–11:22). Build 97 was installed at 11:14 with `scripts/install-latest.sh`. Its report (`dist/install-reports/install-20261129-111447.txt`) ends "exactly one Nexus app installed … build 97".
- Later fixes `b7155ac`, `a538827` and `52d009d` are in build 109 (commit `3ea60ad`). They were checked by the live engine test, unit tests and CI only. Build 109 was not installed.
- Builds 120–122 contain every fix, including `1535893` (accessibility) and the round-2 fixes `c6c3465`, `3b254a6` and `5868dd7`. Build 122 (`b7c625e`) is the final build. The live engine suite was re-run on that code at 23:40–23:45 (9 of 9 passed); the GUI picker was used on build 121 from the browser extension (05, section 10).
- Every build is ad-hoc signed. There is no Developer ID signing and no notarization.

**Environment:** MacBook with Apple silicon, macOS 27.2.1. QA profile `NEXUS_DATA_DIR=/tmp/nxqa`, downloads in `/tmp/nxqa-dl`. The live engine suite used its own throwaway folder under `/tmp`. The user's own Nexus data, settings and browser profiles were not used.
**Site tools in the live suite:** yt-dlp 2026.11.23, Deno v2.9.8, ffmpeg build sha-1f66e9a690a7. They were installed from their official releases and verified in 34 s. No quarantine flag was set on them.
**Legend:** PASS · FAIL · NOT TESTED.

## Summary
| Check | Result | Evidence |
|---|---|---|
| Video qualities in the picker: YouTube, Facebook, Instagram, X | PASS | D1-picker.png, D-facebook.png, D-instagram.png, D-x.png |
| Video qualities in the picker: Dailymotion | Engine: PASS on the final code (480p, H.264 848 × 480 + AAC, 186.8 s, 19,507,773 bytes). GUI: NOT TESTED — at 11:55 the site could not be reached and Nexus said so accurately (D-dailymotion.png) | Live suite test 2 (23:40) |
| Audio rows (M4A, MP3) in the picker | PASS on YouTube in the GUI (build 97, and build 121 from Brave). Other sites: engine PASS on the final code; GUI NOT TESTED | D2-audio-rows.png; live suite test 3 |
| Video download on all 5 sites, checked with ffprobe | PASS | Live suite test 2 (section 2) |
| M4A and MP3 downloads on all 5 sites, checked with ffprobe | PASS | Live suite test 3 (section 3) |
| Silent video (Instagram) | PASS (engine, also on the final code: H.264 640 × 640, no audio); GUI NOT TESTED | Live suite test 2 |
| Video title as the picker heading | PASS | YouTube, Facebook, Instagram and X pickers |
| No duplicate quality rows in the app's picker | PASS | No row repeats in the 4 pickers captured. The extension panel is covered under criterion E (05_BROWSER_EXTENSION_TESTING.md) |
| Playlists and channels (NASA Shorts, @jawed, Dailymotion playlist) | PASS (engine); NASA Shorts also PASS in the GUI | Live suite test 7; P1-playlist-chooser.png, P2-two-selected.png |
| A video listed twice in a YouTube playlist | FAIL in review; fixed in `3b254a6`, with unit tests. Not checked live with such a playlist | Section 5 |
| Page on another site with two videos (w3schools) | PASS (engine, final code: both entries, each H.264 320 × 176 + AAC, 10.03 s, addresses `…#item-1` and `…#item-2`); GUI NOT TESTED | Live suite test 8 |
| LinkedIn, and players that stream in small pieces | NOT TESTED live | Unit tests only (05, section 6) |

## 1. The picker in the app (GUI, build 97)
Path: New Download (⌘N), paste the address, then Download. Each picker shows "Download Video", the video's title, the page address, a Video / Audio only switch and the site's name. Below come one row per quality (container, codec, size) and the buttons Reload Qualities, Cancel and Download.

| Check | Result | Evidence |
|---|---|---|
| YouTube ("Me at the zoo"): video rows | PASS | 240p MP4 · H.264, 1 MB; 144p MP4 · H.264, 641 KB (D1-picker.png, 11:25) |
| YouTube: audio rows | PASS | M4A (AAC ~130k) 309 KB; MP3 (best, converted) 456 KB; Opus (original) 252 KB (D2-audio-rows.png) |
| Facebook (CNN video): video rows | PASS | 1080p 10.6 MB, 720p 7.8 MB, 540p 4.8 MB and 360p 2.2 MB, all MKV · VP9. Then "HD (single file)", MP4, size "—". The list scrolls, and rows below it were not captured (D-facebook.png, 11:53) |
| Instagram reel: video rows | PASS | 720p, 504p, 322p and 240p (MP4 · H.264), then "Single file" (MP4). Every size shows "—" (no size known) (D-instagram.png) |
| X post (news clip): video rows | PASS | 720p 30.9 MB, 480p 13.5 MB, 320p 9 MB (MP4) (D-x.png, 11:54) |
| X post with 2 items | FAIL (minor copy, new) | The picker offers "Choose from All 2 Items…". Above it, a note says "1 more item in this post, coming soon." The two messages disagree. The button was not clicked (D-x.png) |
| Dailymotion: video rows | GUI NOT TESTED (network blocked at 11:55); engine PASS on the final code | see the next row; live suite test 2 |
| Dailymotion: message when the site can't be reached | PASS | "Couldn't Read This Video — Couldn't reach Dailymotion. Check your connection and try again." Download is disabled and Reload Qualities stays available (D-dailymotion.png). The message was accurate: curl also got "connection reset by peer" (11:55) |
| Title as the heading | PASS | YouTube, Facebook, Instagram and X show the video's title. Dailymotion shows "Dailymotion video" because the page could not be read |
| No duplicate rows | PASS | No row repeats in any of the 4 pickers. Facebook and Instagram each add one "single file" row |
| Audio tab on Facebook, Instagram, X and Dailymotion | GUI NOT TESTED. Engine PASS on the final code: M4A and MP3 rows on every site, and both downloaded and checked with ffprobe | live suite test 3 |
| Picker for the Instagram post without sound | GUI NOT TESTED. Engine PASS (section 2, and again on the final code) | live suite test 2 |

Note on sizes: the picker's sizes are estimates. They come from the size the site reports, or from bitrate × duration (`Sources/NexusSiteMedia/SiteFormatPlanner.swift`). Example: the YouTube 240p row said 1 MB, and the saved "Me at the zoo [240p].mp4" is 636 KB (G1-all-downloads.png).

## 2. Live engine suite: video (test 2)
How it ran: `NEXUS_LIVE_TESTS=1 swift test --filter LiveSiteTests` (`Tests/NexusSiteMediaTests/LiveSiteTests.swift`). These are real downloads from the live sites, with no cookies and no browser session. For each site, the suite reads the quality rows and downloads the highest quality at or under 480p (or the smallest offered, if none is that low). Then it checks the file with ffprobe.

A first attempt at 11:10 stopped at GitHub's hourly limit for unauthenticated requests (0 of 60 left). Nexus said "GitHub … is limiting requests … Try again after 11:17" and did not try to get around it. The suite then ran from 11:17 to 11:22.

| Check | Result | Evidence |
|---|---|---|
| YouTube ("Me at the zoo"), 240p | PASS | ffprobe: H.264 320×240 + AAC, 19.06 s |
| Dailymotion, 480p | PASS | ffprobe: 848×480, 186.8 s |
| Facebook (CNN video), 360p | PASS | ffprobe: VP9 360×360 + AAC, 44.5 s |
| Instagram reel, 322p | PASS | ffprobe: 322×572, 13.5 s |
| Instagram post without sound, 640p | PASS | ffprobe: a video stream and no audio stream |
| X post, 480p | PASS | ffprobe: 480×852, 113.5 s |
| Downloads above 480p | NOT TESTED | The suite stays at or under 480p to keep runs short. GUI downloads in this round were 240p and "Up to 480p" |

The evidence log records codec names for YouTube and Facebook only. For the other sites it records frame size and duration. The suite also prints each file's size in bytes, but those numbers were not copied into the evidence log, so they are not given here.

Tests 1 (tool install) and 6 (engine updates, rollback and a tampered engine) are part of the same run. They are reported under criterion C (03_FIRST_TIME_TOOL_INSTALLATION.md).

## 3. Live engine suite: audio only (test 3)
For each site, the suite downloads the M4A row and the MP3 row (MP3 is converted with ffmpeg). It then checks each file with ffprobe. Each file must have an audio stream and no video stream, and the MP3 file must carry MP3 audio.

| Check | Result | Evidence |
|---|---|---|
| YouTube: M4A and MP3 | PASS | Live suite test 3: audio-only files verified |
| X: M4A and MP3 | PASS | Live suite test 3: audio-only files verified |
| Facebook: M4A and MP3 | PASS | Live suite test 3: audio-only files verified |
| Dailymotion: M4A and MP3 | PASS | Live suite test 3: audio-only files verified |
| Instagram reel: M4A and MP3 | PASS | Live suite test 3: audio-only files verified |
| YouTube "Opus (original)" row: download | NOT TESTED | The suite downloads only the M4A and MP3 rows. No Opus file was downloaded in the GUI either |

## 4. Live engine suite: error messages (test 5)
| Check | Result | Evidence |
|---|---|---|
| Unavailable, private or unsupported content: 3 addresses (Dailymotion, YouTube, example.com) | PASS | A plain message for each one (live suite test 5). The GUI message for an unavailable video is in 02_NEW_DOWNLOAD_WORKFLOW.md |

## 5. Playlists and channels
In the engine (test 7), the suite lists each playlist without expanding it, then checks two things: every entry is a video page on the same site, and the entries are numbered in order. It then downloads one entry with the chooser's "Up to 360p" selection. "Up to 360p" counts the shorter side, so a 360×640 portrait Short is within it.

| Check | Result | Evidence |
|---|---|---|
| YouTube channel Shorts (@NASA/shorts) | PASS | 42 entries; entry #1 downloaded, 360×640 |
| Channel with one video (@jawed) | PASS | 1 entry; downloaded, 320×240 |
| Dailymotion playlist x6hynp | PASS | 360 entries, listed in 11.6 s; entry #1 downloaded, 512×288 |
| GUI: ⌘N with the @NASA/shorts address | PASS | "YouTube playlist: Download lists its videos to choose from." |
| GUI: ⌘N form for a channel address | FAIL on build 97; fixed in `a538827`; PASS on build 120 for a playlist address (Probe disabled, "Named after each video") | Probe, File name and Connections were still shown. Covered under criterion B (02_NEW_DOWNLOAD_WORKFLOW.md) |
| GUI: playlist chooser | PASS | "NASA - Shorts", 42 of 42 selected. Filter by title, Select All, Select None, Video / Audio only, the quality menu "Up to 1080p" (Best … 480p) and "Folder named after the playlist" (P1-playlist-chooser.png, 11:26) |
| GUI: 2 items at "Up to 480p" | PASS | "2 of 42 selected", and the button reads "Download 2 Videos" (P2-two-selected.png, 11:27) |
| GUI: both items downloaded | PASS | Both are in `Videos/NASA - Shorts/`. "01 - Become a NASA Astronaut!.mp4": 480×854, 63.5 s, 5.2 MB. "02 - From the Moon to the 50-Yard Line.mp4": 480×854, 38.8 s, 4.8 MB (G1-all-downloads.png) |
| Review of `52d009d`: the same video twice in a YouTube playlist | FAIL (MAJOR) in review; fixed in `3b254a6` | The rule gave entries that share an address a position on the list page, so a playlist that lists one video twice got positions on the playlist address, and every copy failed. Now positions are used only for entries without a page of their own, and only when the list page is itself an engine page. Unit tests |
| Review of `52d009d`: minor points | Fixed in `3b254a6`, with unit tests | Entries are fetched from the page by position, not from a direct media link that can expire; empty entries keep their positions |

## 6. Pages on other sites, and pages with several videos
| Check | Result | Evidence |
|---|---|---|
| Page with no video (example.com) | PASS | ⌘N offers "Find Videos on This Page" (B8-plain-page.png). The picker then says "Couldn't Read This Video — Nexus can't find a video at this address." (B9-no-video.png) |
| Page on another site goes to the engine without a session | PASS | Live suite test 8 checks this before it reads the page. Commit `b7155ac`, verified live: "No session either way: other sites have no cookie domains and the download gets no cookies." |
| w3schools page with two videos, first run (11:17–11:22) | PASS (app); the test expectation was wrong | Nexus listed the 2 videos in the playlist chooser, as designed. The test expected quality rows and failed. `b7155ac` corrected the test, and entry 1 was saved as H.264 320×176 + AAC, 10.03 s |
| Picking both videos on that page | FAIL before `52d009d`; PASS after (engine) | Before the fix, the second video was skipped as a duplicate of the first (CHANGELOG). Now videos that share an address are fetched by their position on the page and saved as `<page>#item-N`. Live test 8 downloaded both, each H.264 320×176, 10.03 s (the page shows `mov_bbb.mp4` twice) |
| Unit tests for the fix | PASS | "Several videos on one page: each keeps its own media link, or else its position on the page" and "Videos that share their page's address download by position, each as its own download". Both are among the 694 Swift tests that passed for build 109 (`dist/release/release-report.txt`). CI was green at `cc1ba66` and `80b0310` |
| The same page through the GUI (⌘N → Find Videos on This Page → chooser → download two) | NOT TESTED | Engine PASS on the final code (live suite test 8) |
| LinkedIn, and players that stream in small pieces (HLS/DASH) on other sites | NOT TESTED | No such page was run in this round |

## 7. Related: the picker's message and accessibility clients
| Check | Result | Evidence |
|---|---|---|
| An accessibility client reads the picker after "Couldn't Read This Video" | FAIL on build 97; fixed in `1535893`; PASS on build 120 (three full accessibility walks in about 0.3 s each, app responsive) | Twice, after sessions of about 10 minutes, the main thread spent minutes inside one accessibility request and the UI stopped responding. Root cause, reproduced headlessly 9 of 9 times: the message view (ContentUnavailableView) in a sheet that had already drawn makes an endless layout loop. With the fix: 2 ms and no loop. CI was green with it (`80b0310`). VoiceOver itself was not tested end to end. Also in 02_NEW_DOWNLOAD_WORKFLOW.md (finding N4) and under criterion G |

## Findings
| Check | Result | Evidence |
|---|---|---|
| X post with 2 items: "1 more item in this post, coming soon." appears next to "Choose from All 2 Items…" | FAIL (minor copy, new, not yet filed) | D-x.png. The note comes from `Sources/NexusSiteMedia/SiteFormatPlanner.swift`, line 66, at `80b0310` |
| Live test 8 expected quality rows on a page with two videos | PASS (test corrected in `b7155ac`) | Evidence log; commit message |
| Page with several videos: the second video skipped as a duplicate | PASS (engine) after `52d009d` | Live test 8 downloaded both |
| ⌘N form for a channel address showed Probe, File name and Connections | Fixed in `a538827`; PASS on build 120 (partly, see 02) | 02_NEW_DOWNLOAD_WORKFLOW.md |
| The same video twice in a YouTube playlist: every copy failed | Fixed in `3b254a6` (unit tests) | Release-candidate review |
| Playlist positions, minor points (links that expire, empty entries, more than 1,000 entries) | Fixed in `3b254a6` (unit tests) | Release-candidate review |
| Accessibility request on the picker's message froze the app | Fixed in `1535893`; PASS on build 120 | Section 7 |

## Open items
**Engine only on the final code (GUI not re-run)**
- Dailymotion, and the audio rows on Facebook, Instagram, X and Dailymotion: engine PASS at 23:40; the GUI picker was not opened for them.
- The Instagram post without sound, and the w3schools page with two videos: engine PASS; not opened in the GUI.
- A YouTube playlist that lists the same video twice: fixed with unit tests; not checked live.

**NOT TESTED**
- LinkedIn, and players that stream in small pieces (HLS/DASH) on other sites. Not run in this round.
- Downloads above 480p. Reason: the suite stays at or under 480p to keep runs short, and the GUI downloads were 240p and "Up to 480p".
- Opus download. Reason: the suite downloads only M4A and MP3, and no Opus file was downloaded in the GUI.
- "Choose from All 2 Items…" on the X post. Reason: it was not clicked.
- VoiceOver end to end. Reason: not part of this round, and never claimed.

**New finding to file**
- The X note "1 more item in this post, coming soon." is out of date next to the "Choose from All 2 Items…" button (see Findings).
