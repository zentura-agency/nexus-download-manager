# Final release report: Nexus Download Manager 1.0.0

| | |
|---|---|
| Date | 2026-11-29 |
| Final build | **1.0.0 (122)**, commit `22a6a4a`, built 17:30–17:36Z, installed 23:36 with `scripts/install-latest.sh` |
| Builds covered | 91 (`23f5a7d`, installed 09:16) · 97 (`7aa8b72`, installed 11:14; first GUI and live run) · 109 (`eff0099`; automated checks only) · 120 (`3c33e03`, installed 23:04; app re-checks) · 121 (`fa6eb93`, installed 23:20; browser runs) · **122 (`22a6a4a`, installed 23:36; final)** |
| Main branch | `22a6a4a` (commit 122). CI: green on `298f731` (run 46291921396, first try). `298f731` changes only CI: two timing tests run in their own step, with unchanged limits |
| Environment | MacBook with Apple silicon, macOS 27.2.1 |
| QA profile | `NEXUS_DATA_DIR=/tmp/nxqa`, downloads in `/tmp/nxqa-dl`; Chrome, Brave and Firefox each with a throwaway profile in `/tmp` |
| User's data | Untouched by the tests. Each install replaced only the app, after a database snapshot. Record counts were the same before and after the last three installs: downloads 0, history 0, queue 1, categories 6, torrents 2, browser integrations 3 |
| Times | Local time (UTC+6). Release reports record UTC and are marked Z |
| Commit IDs | The history was rewritten on 2026-11-30 to remove a personal e-mail address from commit metadata. This report uses the new IDs; build reports made before then use the old ones (old `b7c625e` = new `22a6a4a`). Full table: [COMMIT_ID_MAP.md](COMMIT_ID_MAP.md) |

## Decision

**Released.** Build 122 passed every automated release check, was installed as the only Nexus app, and passed the live browser runs in Chrome, Brave and Firefox. It is published as GitHub release **v1.0.0** (tag `v1.0.0` → `22a6a4a`). The three MAJOR defects from the release-candidate review, the accessibility freeze, and two bugs found in this round's live runs (button placement on YouTube, interface sounds listed in Firefox) are fixed in it.

What this does not cover is listed under NOT TESTED below. The main gaps are some GUI checks (window resize, keyboard beyond ⌘N, light theme on sheets, the GitHub-wait screens), live checks on LinkedIn and other streaming players, MP3 through the app, and VoiceOver.

Builds 121 and 122 differ from build 120 only in the browser extension (`git diff 3c33e03..22a6a4a`: 4 files under `BrowserExtensions/`). So the app checks made on build 120 hold for the final build.

Every build is ad-hoc signed. There is **no Developer ID signing and no notarization**. VoiceOver was **not tested end to end**. Safari was excluded from this QA round.

Of 87 checks below: **74 PASS, 0 FAIL, 13 NOT TESTED**. "PASS (engine)" and "PASS (unit tests)" count as PASS and say what was verified; five checks are PASS only through the engine or unit tests, not the app (Dailymotion qualities, MP3, silent video, pages with several videos, the same video twice in a playlist). No check is left open as FAIL: each FAIL found during the round was fixed and re-checked.

The numbered reports in this folder give the details per area, starting with `01_INSTALLATION_AND_BUILD_VERIFICATION.md`.

## What was asked

- **A.** Install and launch the new build with `scripts/install-latest.sh`: exactly one Nexus app, previous build archived, database snapshot, launch verified, user data kept.
- **B.** New Download (⌘N) with YouTube, Dailymotion, Facebook, Instagram and X addresses, an invalid address, a page without a video, an unavailable video, and Cancel.
- **C.** The first-use prompt for the site tools: it appears, installs, retries, stops retrying when the window closes, and shows "Waiting for GitHub" under GitHub's rate limit.
- **D.** The quality picker on the 5 sites: video qualities, M4A, MP3, silent video, files checked with ffprobe.
- **E.** The extension's "Download this video" in Chrome, Brave and Firefox: detection, hand-off, right address, right picker, no duplicates, graceful failures. Plus the redesigned overlay and the title header.
- **F.** Journeys: browser to download, address to download, audio only, pause and resume, cancel and cleanup.
- **G.** Interface: themes, resizing, minimum window size, Details panel, dialogs, keyboard, focus, overflow.
- **Feature requests:** several files and playlists; virus checks and warnings before risky downloads; players that stream in small pieces (LinkedIn, any site); no duplicate "choose quality" rows; the video title as panel header; a more professional overlay; a README with installation and limitations; publishing on GitHub with a pull-request workflow; update notifications for installed copies.
- **Final validation:** Swift tests, extension tests, release checks, a new build number, the DMG in `dist/release`.

## What was delivered

### Features

- **Playlists and channels:** YouTube playlists and channels, Dailymotion playlists. Up to 1,000 items are listed. Each chosen item is a numbered download in a folder named after the playlist (`6e3d5e2`; positions fixed in `64ecd5a`).
- **Several files:** Batch Download (⌘B) lists the files on a folder page (Apache, nginx, h5ai), with a checklist, file-type switches and an optional subfolder (`6e3d5e2`).
- **Any-site videos and LinkedIn:** the yt-dlp engine reads other sites' pages. ⌘N offers *Find Videos on This Page*, also for stream playlists (`.m3u8`, `.mpd`) and page addresses with a dot (`813f2e6`). Pages with several videos open the chooser (`6e3d5e2`, `1ffac6c`).
- **Download safety:** a warning before a program or installer from a new site, over plain http, from a bare IP address or look-alike domain, or with a disguised name. *Trust this site* per site. After download, a Gatekeeper check, and a ClamAV scan if ClamAV is installed (`6e3d5e2`).
- **Browser extension:** the panel is titled with the video's name, one row per stream, a button on any site's player, and "Download this playlist" in the popup (`1ffac6c`). Private windows never send cookies (`23f5a7d`).
- **Overlay redesign:** a light card with a separate, full-size ×. Players under 300 px get an icon-only button. Page styles can no longer squeeze it (`969a52f`, `cc18899`). Right-to-left titles, high-contrast mode and a pressed state (`3c33e03`). The button sits on what the player shows and follows it (`fa6eb93`).
- **Update notifications:** Sparkle checks the newest GitHub release's `appcast.xml` about once a day. An update installs only with the project's Ed25519 signature. `scripts/make-appcast.sh` signs a release (`b0b0a6e`).

### Publishing

- Public repository `github.com/zentura-agency/nexus-download-manager`, MIT license. Topics are set, the wiki and projects are off, and branches are deleted on merge.
- Private vulnerability reporting, Dependabot alerts, secret scanning and push protection are on.
- The history was checked before the first push. No commit holds a secret or key. The private update key is not in the repository.
- A user-guide README, a contribution guide, a code of conduct, a security policy, pull-request and issue templates, code owners and CI.
- CI builds and tests every pull request and every push to `main`.
- GitHub release: **v1.0.0 published** on 2026-11-29 (`github.com/zentura-agency/nexus-download-manager/releases/tag/v1.0.0`), marked latest, with `NexusDownloadManager.dmg`, `NexusDownloadManager-ARM64.zip`, `SHA256SUMS.txt` and `appcast.xml`. Downloaded back from GitHub, the DMG and ZIP match `SHA256SUMS.txt`, and `releases/latest/download/appcast.xml` returns the build-122 appcast.
- Ruleset "Protect main" applied after the release: a pull request with a code-owner approval and both CI checks is required; no force-push or deletion.
- The commits carry the author's configured git e-mail address. It is public with the history.

## Results

Statuses: PASS, FAIL, NOT TESTED. A FAIL found on an earlier build and fixed since is shown with its fix and re-check.

| Area | PASS | FAIL | NOT TESTED |
|---|---:|---:|---:|
| A. Install and launch | 8 | 0 | 0 |
| B. New Download (⌘N) | 10 | 0 | 0 |
| C. Site-tool prompt | 5 | 0 | 3 |
| D. Quality picker | 10 | 0 | 0 |
| E. Browser extension | 8 | 0 | 2 |
| F. Journeys | 5 | 0 | 0 |
| G. Interface | 7 | 0 | 6 |
| Feature requests | 14 | 0 | 2 |
| Final validation | 7 | 0 | 0 |
| **Total (87)** | **74** | **0** | **13** |

### A. Install and launch (`scripts/install-latest.sh`)

| Check | Result | Evidence |
|---|---|---|
| DMG and app checked before install | PASS | build 122: DMG SHA-256 `56e93d5b…` matches `SHA256SUMS.txt`; bundle id, signature and arm64 verified (`install-20261129-233619.txt`) |
| Previous build archived | PASS | build 121 archived and verified as `dist/backups/apps/NexusDownloadManager-1.0.0-build121-f48e5a987e37.app.zip` (builds 97 and 120 the same way at 23:04 and 23:20) |
| Database snapshot | PASS | `~/Library/Application Support/NexusDownloadManager/Backups/pre-install-20261129-233619` |
| Launch verified | PASS | pid 60553 from `/Applications`, up 5 s, IPC listening |
| Exactly one Nexus app | PASS | "RESULT: exactly one Nexus app installed … build 122"; Launch Services now lists only `/Applications/NexusDownloadManager.app` |
| User data kept | PASS | record counts read-only before and after the installs of builds 120, 121 and 122: identical |
| Installer regression suite | PASS | `scripts/tests/install-latest/run.sh`: "RESULT: 71 passed, 0 failed" (23:45) |
| User's Nexus left as found | PASS | it was not running before; after each launch check it was quit again |

### B. New Download (⌘N)

| Check | Result | Evidence |
|---|---|---|
| YouTube video address | PASS | build 97: "YouTube page: Download shows its video and audio qualities"; Probe disabled; "Named after the video" (B3-video-url.png) |
| Dailymotion, Facebook, Instagram and X addresses | PASS | build 97: each showed its own line |
| Invalid address refused | PASS | build 97: Download disabled (B7-invalid.png) |
| Invalid address explained in plain words | PASS | FAIL on build 97 ("Invalid URL: invalid host"); fixed in `b58f20e`/`813f2e6`. Build 120: "That doesn't look like a web address. Check it, or paste one like https://example.com/file.zip."; `nas:5000/movies/file.mkv` → "Add https:// (or http://) at the start of the address." |
| Web page without a video | PASS | example.com → Find Videos → "Couldn't Read This Video — Nexus can't find a video at this address." (B9-no-video.png; again on build 120, R2-error-sheet.png) |
| Unavailable video | PASS | "This video isn't available. It may have been removed or made private, or the link is wrong." (B4-unavailable.png; live suite on the final code, 3 cases) |
| Cancel and Escape | PASS | build 97: both close the sheets (G3-after-escape.png); Cancel on the safety alert added no record |
| Playlist or channel address | PASS | FAIL on build 97; fixed in `b58f20e`. Build 120: "YouTube playlist: Download lists its videos to choose from.", Probe disabled, "Named after each video". Hidden fields not recorded |
| Direct file link (`Setup.dmg`) | PASS | FAIL on build 97 (offered Find Videos); build 120: no hint and no Find Videos |
| Stream playlist (`.m3u8`) and a page address with a dot | PASS | review finding (MAJOR) fixed in `813f2e6`; build 120: both show the site-engine hint and Find Videos |

### C. First-use prompt for the site tools

| Check | Result | Evidence |
|---|---|---|
| Prompt on first use | PASS | build 97, QA profile without tools: "Install site video support" with yt-dlp (GPLv3+), Deno (MIT), ffmpeg (GPL), checksums, about 130 MB (C2-after-download.png) |
| Prompt names LinkedIn and other sites | PASS | FAIL on build 97 (5 sites only); fixed in `40c5c36`. Build 122, fresh profile: "…from YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn and many other sites." The install then completed and recorded each tool's checksum (03). The test did not press Install and Continue: user input reached the window after the test had brought Nexus to the front, and GUI testing stopped there | |
| Install | PASS | build 97: "Downloading and checking yt-dlp, Deno and ffmpeg…" (C3-installing.png); `state.json` holds each archive's SHA-256 and source address |
| Install, update, rollback and tamper (live suite, final code) | PASS | yt-dlp 2026.11.23, Deno v2.9.8, ffmpeg sha-1f66e9a690a7 verified, no quarantine; nightly 2026.11.24.232653 installed; rollback to 2026.11.23; a tampered yt-dlp refused ("failed its safety check and was set aside") and reinstalled |
| GitHub rate limit reported | PASS | 11:10, limit at 0/60: "GitHub … is limiting requests … Try again after 11:17"; no bypass |
| "Waiting for GitHub" in the window | NOT TESTED | GitHub's limit was not reached during a GUI run. Unit tests only |
| Retry after the wait | NOT TESTED | not reached in the GUI. Unit tests only |
| Closing the window stops retrying | NOT TESTED | not reached in the GUI. Unit test only |

### D. Quality picker

| Check | Result | Evidence |
|---|---|---|
| YouTube qualities | PASS | "Me at the zoo": 240p 1 MB and 144p 641 KB, MP4 · H.264 (D1-picker.png; again on build 121 from all three browsers) |
| Facebook qualities | PASS | 1080p, 720p, 540p, 360p (D-facebook.png) |
| Instagram qualities | PASS | 720p, 504p, 322p, 240p (D-instagram.png) |
| X qualities | PASS | 720p, 480p, 320p (D-x.png) |
| Dailymotion qualities | PASS (engine) | final code: 480p H.264 848 × 480 + AAC, 186.8 s, 19,507,773 bytes. In the app at 11:55 Dailymotion reset the connection and Nexus said so accurately (D-dailymotion.png); the app picker was not re-opened |
| Video files checked with ffprobe (live suite, final code) | PASS | YouTube 240p H.264 320 × 240 + AAC, 19.06 s; Dailymotion 480p, 186.8 s; Facebook 360p VP9 + AAC, 44.5 s; Instagram 322p H.264 322 × 572, 13.5 s; X 480p H.264 480 × 852, 113.5 s |
| M4A | PASS | all 5 sites (live suite, final code); in the app: "Me at the zoo.m4a", AAC, 309,157 bytes (build 121, from Brave) |
| MP3 | PASS (engine) | all 5 sites (live suite, final code). Not downloaded through the app |
| Silent video | PASS (engine) | Instagram 640 × 640, no audio track (live suite, final code). Not opened in the app |
| Video title as the picker heading | PASS | D1-picker.png, D-facebook.png, D-instagram.png, D-x.png |

### E. Browser extension (build 121, the final extension code is in build 122)

| Check | Result | Evidence |
|---|---|---|
| Chrome: extension loads, ID matches the helper | PASS | Load unpacked from the installed app; `nmnhkajmgppenbhgoeaggdecmedfajkg` (E5-loaded.png) |
| Chrome: button placement on YouTube | PASS | FAIL on build 120 (over the search bar, then off the corner; YouTube hides a paused video outside its player and sizes the player late). Fixed in `fa6eb93`; build 121: at the player's top-right corner (E-b121-yt-121.png), also with YouTube's hidden-video state reproduced |
| Chrome: reaches the app with the right address and picker | PASS | "Download Video", "Me at the zoo", `https://www.youtube.com/watch?v=jNQXAC9IVRw`, 240p / 144p |
| No duplicate entries | PASS | one "Download this video" row in all three browsers (E-b121-yt-panel.png, E-b121-brave-panel.png, E-b122-ff-panel.png) |
| Graceful failures (Nexus not running, helper missing) | NOT TESTED live | unit tests only |
| Brave | PASS | `--load-extension` from the installed app; same placement and panel; M4A download |
| Firefox (temporary add-on) | PASS | loaded with the debugging protocol's `installTemporaryAddon` (what about:debugging's button sends); placement and download PASS. FAIL found: YouTube's 6 KB interface sounds listed in the panel (E-b121-ff-panel.png), because Firefox reports a size-less 304 first. Fixed in `22a6a4a`; PASS with the add-on from the build-122 app (E-b122-ff-panel.png) |
| Safari | NOT TESTED | excluded from this QA round |
| Redesigned overlay | PASS | live in Chrome, Brave and Firefox: light card, separate ×, panel. The owner's acceptance is not recorded |
| Video title as the panel header | PASS | "Me at the zoo" heads the panel in all three browsers |

### F. End-to-end journeys

| Check | Result | Evidence |
|---|---|---|
| F1 browser → Nexus → quality → download | PASS | build 121: Chrome "Me at the zoo [240p] (1).mp4" and Firefox "… (2).mp4", each 635,506 bytes, H.264 320 × 240 + AAC, 19.06 s; Brave "Me at the zoo.m4a", 309,157 bytes, AAC |
| F2 new address → quality → download | PASS | build 97: "Me at the zoo [240p].mp4", H.264 320 × 240 + AAC, 19.06 s; quarantine flag set by Nexus |
| F3 audio only | PASS | app: M4A through the picker (build 121); engine: M4A and MP3 on all 5 sites (final code). MP3 through the app: not run |
| F4 pause → resume → completion | PASS | build 97, HTTP 40 MB, 8 connections: SHA-256 equal to the original. Live suite (final code): paused at 3.07 MB with the partial kept, resumed, finished at 59.4 MB, H.264 854 × 480 |
| F5 cancel → cleanup | PASS | build 97: Cancelled, `.nexuspart` deleted (F2-after-cancel.png). Live suite (final code): Cancel stops the engine, 0 engine processes left |

### G. Interface

| Check | Result | Evidence |
|---|---|---|
| Light, Dark and System themes | PASS | build 97: switch and persist (G4-light-main.png, G4-light-settings.png, G5-dark-settings.png) |
| Window resize | NOT TESTED | not run this round (earlier rounds: FINAL_MINIMUM_WINDOW_SIZE_REPORT.md) |
| Minimum window size | NOT TESTED | not run this round |
| Details panel | PASS | build 97: source, file, live segments (8 ranges), safety check (F1-details-running.png, G2-details-safety.png) |
| Dialogs | PASS | build 97: New Download, Download Video, the playlist chooser, Download Several Links, the site-tool prompt, the safety alerts and Settings used and closed; ⌘W closes Settings |
| Tab and Shift+Tab | PASS | build 97, ⌘N |
| Return | PASS | build 97: in the URL field, Return fills the file name, as designed |
| Escape | PASS | build 97: closes sheets (G3-after-escape.png) |
| Focus outside the ⌘N form; Return and Escape on the safety alerts; tab order in other sheets | NOT TESTED | needs keyboard input, which was not sent while the Mac was in use |
| Sheets and alerts in the light theme | NOT TESTED | only the main window and Settings were captured light |
| Overflow | NOT TESTED | not run as a separate check; one long X title was cut cleanly with an ellipsis (D-x.png) |
| No freeze when an accessibility client reads a sheet | PASS | FAIL on build 97 (seen twice). Fixed in `f4fb9c6`. Build 120: with "Couldn't Read This Video" on screen, three full accessibility walks of 224 elements took 0.28–0.31 s; CPU back to 0.5% |
| VoiceOver end to end | NOT TESTED | not part of this round; never claimed |

### Feature requests

| Check | Result | Evidence |
|---|---|---|
| Several files from a folder page | PASS | build 97: "Found 5 files", chips, folder "Season 01", risk banner, "Add these programs anyway?", 3 finished (BA1-folder-page.png, BA2-risk-alert.png) |
| Playlist links | PASS | app (build 97): 42-item chooser, 2 items at "Up to 480p" finished in `Videos/NASA - Shorts/`. Live suite (final code): NASA Shorts 42 entries; Dailymotion playlist x6hynp, 360 entries; one item each downloaded |
| Channel links | PASS | live suite (final code): `@jawed/videos`, 1 entry, downloaded at 320 × 240 |
| Pages with several videos | PASS (engine) | live suite (final code): w3schools page, 2 entries (`…#item-1`, `…#item-2`), both downloaded, H.264 320 × 176, 10.03 s. Not run through the app |
| Same video twice in one YouTube playlist | PASS (unit tests) | FAIL in the release-candidate review (MAJOR). Fixed in `64ecd5a`; not checked live with such a playlist |
| Warning before risky downloads | PASS | build 97: "Be careful with this download", "Download this file anyway?" (S1, S2); Cancel added no record |
| Check after download (Gatekeeper) | PASS | Details › Safety Check for `Setup.dmg`: "unsigned — Not signed: macOS will block it…" (G2-details-safety.png) |
| ClamAV scan | NOT TESTED | needs ClamAV installed |
| Players that stream in small pieces (LinkedIn, any site) | NOT TESTED live | unit tests only; no LinkedIn page was run |
| No duplicate "choose quality" rows | PASS | unit test; live on YouTube in three browsers |
| Video title as panel header | PASS | see E |
| A more professional overlay | PASS | see E. The owner's acceptance is not recorded |
| README with installation and limitations | PASS | `README.md`; the DMG's "Installation Instructions.md" is identical to `docs/INSTALLATION.md` (build 122) |
| Published on GitHub | PASS | public repository, MIT, security settings on, history checked before the push |
| Pull-request workflow | PASS | CI runs on every pull request; PR template and `CODEOWNERS`; ruleset "Protect main" active since after the release (pull request, code-owner review, resolved threads, both CI checks; no force-push or deletion). These final reports went in through a pull request | |
| Update notifications | PASS | local end-to-end test: update window, Install Update, relaunched as 1.0.1 with the same data (U1-update-alert.png, U2-ready-to-install.png); Check Now with automatic checks off (C3-update-alert-check-now.png) |
| Update feed on GitHub | PASS | `releases/latest/download/appcast.xml` returns the build-122 appcast; its ZIP address answers 200 with 13,443,669 bytes. An installed copy checking this feed was not run (the installed build is already the newest) | |

### Final validation (build 122)

| Check | Result | Evidence |
|---|---|---|
| Swift tests | PASS | 715 tests in 10 targets passed, 0 failed (`release-build122/release-report.txt`) |
| Extension tests | PASS | 70 passed, 0 failed |
| Release checks | PASS | bundle verified (arm64, `com.nexusdm.NexusDownloadManager`, macOS 14.0, no external libraries), launch smoke test, `verify-release.sh` 26 checks |
| New build number | PASS | 1.0.0 (122) = commit count of `22a6a4a`; clean tree |
| DMG in `dist/release` | PASS | `NexusDownloadManager.dmg`, 14,280,695 bytes, SHA-256 `56e93d5b5e69fc3f7cb3d4d32d7ef3217eeb5685cddb3db5586d86c137e27b76`; mounted read-only: build 122, feed and key from `scripts/release.config`, Applications link, instructions identical |
| ZIP and appcast | PASS | `NexusDownloadManager-ARM64.zip`, 13,443,669 bytes, SHA-256 `d03a54bdddcad808f037ddbeba50a5e70756b01d6831863097f922aa9f143472`; `appcast.xml` for build 122, signature verified. Backup: `dist/backups/release-build122` |
| CI on the final commit | PASS | run 46291921396 on `298f731`, every step on the first try (rate limiter alone 2.61 s, inserts 0.79 s). On `22a6a4a` (run 46290635914) these two timing tests missed their limits inside the parallel run on all four attempts; the limits were not loosened | |

Builds made today:

| Build | Commit | Swift tests | Extension tests | Release checks | DMG SHA-256 | Use |
|---|---|---|---|---|---|---|
| 91 | `23f5a7d` | 654 passed | 56 passed | 26 | `a6f0f6ba…` | installed 09:16 |
| 94 | `b0b0a6e` (dirty, test-only changes) | 682 passed | 62 passed | 26 | `25656e7c…` | backed up |
| 96 | `5507f1a` | 682 passed | 62 passed | 26 | `03c4ed0b…` | backed up |
| 97 | `7aa8b72` | 685 passed | 62 passed | 26 | `1dfa7b6b…` | installed 11:14; first GUI and live run |
| 109 | `eff0099` | 694 passed | 67 passed | 26 | `69faad57…` | backed up; not installed |
| 120 | `3c33e03` | 715 passed | 68 passed | 26 | `627a3f3d…` | installed 23:04; app re-checks |
| 121 | `fa6eb93` | 715 passed | 69 passed | 26 | `0f6fedcf…` | installed 23:20; browser runs |
| **122** | **`22a6a4a`** | **715 passed** | **70 passed** | **26** | **`56e93d5b…`** | **installed 23:36; final** |

## Bugs found and fixed today

| # | Bug | Found by | Fix | Verified by |
|---|---|---|---|---|
| 1 | Check Now did nothing while automatic update checks were off | source review and the update test | `7aa8b72` | 3 tests; Check Now opened the update window |
| 2 | `make-appcast.sh` failed under macOS bash 3.2 | release step | `c8c9e59` | appcasts for builds 97 and 122 written and verified |
| 3 | Swift 6.3 build: a local `options` shadowed the function it called | CI | `3d7dcb7` | CI build |
| 4 | Swift 6.3.3 compiler crash (IRGen) in the torrent file priority picker | CI | `b7b447b` | CI build |
| 5 | A test helper was ambiguous on Swift 6.3 | CI | `01309bc` | CI tests |
| 6 | Engine output lost on a busy Mac: a 5 s guard discarded a quick tool's late output | CI | `329c2a0` | CI; review probe (old 0 of 1001 lines, new all); ThreadSanitizer clean |
| 7 | Pages with several videos: the second entry taken for a duplicate | live suite | `1b14e5b`, `329c2a0` | live test 8, also on the final code |
| 8 | ⌘N: a playlist or channel address showed Probe, File name and Connections | GUI QA | `b58f20e` | unit tests; build 120 |
| 9 | ⌘N: "Invalid URL: invalid host" instead of plain words | GUI QA | `b58f20e`, `329c2a0`, `813f2e6` | unit tests; build 120 |
| 10 | ⌘N: a link to a file offered "Find Videos on This Page" | GUI QA | `b58f20e` | unit tests; build 120 |
| 11 | The site-tool notice named only 5 sites; the README gave the wrong yt-dlp license | GUI QA | `40c5c36` | unit test |
| 12 | The in-page button broke on pages (a CSS reset outranked its padding and width) | GUI QA (owner: "not professional at all") | `969a52f`, `cc18899` | style tests; live in three browsers |
| 13 | The app froze when an accessibility client read a sheet showing a message | GUI QA (seen twice) | `f4fb9c6` | harness (9/9 hangs before, 2 ms after); guard test; build 120 live |
| 14 | The pool-fairness test (B35) used a fixed 2 s wait | CI | `7b0c88b` (test only) | CI |
| 15 | A tool that keeps writing held the engine's `run()` with no time limit; Cancel and the timeout couldn't end it (MAJOR); a forking grandchild could survive; the last line could arrive after `run()` returned | release-candidate review | `2457a3c` | 7 new ChildProcess tests; 715 Swift tests; live suite on the final code |
| 16 | A video listed twice in a YouTube playlist: every copy failed (MAJOR); empty entries shifted positions; direct links could expire | release-candidate review | `64ecd5a` | unit tests; live tests 7 and 8 on the final code |
| 17 | `.m3u8` and `.mpd` addresses lost "Find Videos on This Page" (MAJOR); address-advice minors | release-candidate review | `813f2e6` | unit tests; build 120 |
| 18 | Overlay minors: right-to-left titles, high-contrast edge, pressed main row, a hovered button moved by the hide timer | release-candidate review | `3c33e03` | style tests |
| 19 | The in-page button was drawn over YouTube's search bar or away from the corner | live check, build 120 | `fa6eb93` | test with the measured YouTube numbers; live in Chrome, Brave and Firefox |
| 20 | Firefox listed YouTube's interface sounds in the panel | live check, build 121 | `22a6a4a` | test; live with the build-122 add-on |

Not fixed (minor, from the review): the panel's custom CSS properties have no prefix (they live inside a closed shadow root, so a page can't collide with them), and pages that use CSS zoom can misplace the button. Also open: on an X post with 2 items, the picker says "1 more item in this post, coming soon." next to a "Choose from All 2 Items…" button that already lists them (D-x.png). And after Cancel, the Segments tab says "Segment details appear once the download starts." (F2-after-cancel.png). Neither is filed yet.

## Known limitations

From the README's Limitations section:
- **Signing:** ad-hoc signed. No Developer ID signing, no notarization. Users allow the first launch once.
- **Keychain after updates:** macOS may ask once for the login password before Nexus can read a saved password or cookie. Click **Always Allow**.
- **Safari:** the extension needs "Allow Unsigned Extensions" each time Safari starts. Safari can't forward cookies.
- **Platform:** Apple silicon only, macOS 14 or later.
- **Extensions:** Chromium browsers load them unpacked. Firefox loads a temporary add-on, which must be loaded again after each restart. Neither is in a store.
- **Site videos:** they depend on yt-dlp and can fail when a site changes, until yt-dlp updates. No DRM, no live streams, no content behind logins you haven't allowed.
- **Playlists:** at most 1,000 items. YouTube mixes aren't offered.
- **Folder pages:** a page that builds its list with JavaScript can't be read from its address.
- **Safety checks:** Nexus isn't an antivirus. ClamAV scanning needs ClamAV installed.
- **VoiceOver:** not tested end to end.

Seen in this round:
- GitHub allows 60 unauthenticated requests an hour per network. The tool install can wait ("Waiting for GitHub") and never skips a check.
- A site can drop the connection, as Dailymotion did at 11:55. Nexus reports it in plain words.
- Chrome 158 ignores `--load-extension`; Brave honours it.
- CI's shared runner is slower than this Mac. Timing tests can miss their limits there; their limits were not loosened.

## Open items

- The owner's acceptance of the redesigned in-page button (not recorded).
- Fix or file the X multi-item notice ("coming soon" next to "Choose from All 2 Items…") and the Segments text after Cancel.
- The panel's CSS zoom case (minor, older than the redesign).
- GitHub Actions warns that Node.js 20 actions are deprecated (`actions/checkout@v4`, `actions/setup-node@v4`, `actions/cache@v4`); they run on Node.js 24 for now.

NOT TESTED:
- VoiceOver end to end. Reason: not part of this round; never claimed.
- Safari. Reason: excluded from this QA round.
- ClamAV scanning. Reason: needs ClamAV installed.
- Window resize, minimum window size, overflow, the light theme on sheets, and keyboard checks beyond ⌘N. Reason: not run this round; keyboard input was not sent while the Mac was in use.
- "Waiting for GitHub", the retry, and closing the window to stop it. Reason: GitHub's limit was not reached during a GUI run.
- LinkedIn and other streaming players live; extension failure messages live. Reason: not run.

Not done:
- Developer ID signing and notarization. Reason: no Developer ID identity and no notary credentials; every build is ad-hoc signed.
