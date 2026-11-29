# Browser extension testing

Date: 2026-11-29.

Builds covered:
- **Build 97** (1.0.0, commit `7aa8b72`), installed with `scripts/install-latest.sh` at 11:14 and run as a QA instance for the live Chrome check. The extension loaded in that check was version 1.0.0 from before the redesign: the in-page panel from `1ffac6c`, with the gradient "pill" button.
- **Build 109** (commit `eff0099`): the redesigned button and panel (`969a52f`, `cc18899`) and 67 extension tests. Its release report says "dirty" only because `ci.yml` was edited during packaging.
- **Build 121** (commit `fa6eb93`), installed with `scripts/install-latest.sh` at 23:20. It has the round-2 overlay fixes (`3c33e03`) and the placement fix found in this round (`fa6eb93`, section 10). All three browsers ran the extension from this build's app bundle.
- **Build 122** (commit `22a6a4a`): build 121 plus the Firefox fix found in this round (section 10). It changes only the extension's network filter. In Firefox that fix was checked live, loaded from `BrowserExtensions/dist/firefox`.

Environment: MacBook with Apple silicon, macOS 27.2.1. QA profile `NEXUS_DATA_DIR=/tmp/nxqa`. Google Chrome 158, Brave and Firefox, each with its own throwaway profile in `/tmp`. The user's own data, browsers and browser profiles were untouched.

Scope: the in-page "Download this video" button and its panel, in Chrome, Brave and Firefox. Safari was excluded from this QA round. Brave and Firefox ran on build 121 (section 10).

Statuses used in this report:
- **PASS**
- **FAIL**
- **NOT TESTED**

## Summary
| Check | Result | Evidence |
|---|---|---|
| No personal browser profile used | PASS | section 1 |
| Chrome 158 loads the extension; its ID matches the helper | PASS | section 2 |
| The button appears on a YouTube video (Chrome) | PASS | section 3 |
| Old button design | FAIL: owner's verdict, and a CSS bug. Redesigned in build 109 | sections 3 and 4 |
| Redesigned button and panel | PASS: renders and tests; live in Chrome, Brave and Firefox on build 121 | sections 5, 8 and 10 |
| Video title as panel header | PASS: live in all three browsers ("Me at the zoo") | sections 6 and 10 |
| No duplicate "choose quality" rows | PASS: unit tests; live on YouTube, one row in all three browsers | sections 6 and 10 |
| Extension tests | PASS: 69 of 69 (build 121); 70 of 70 with the Firefox fix | sections 7 and 10 |
| Button placement on YouTube | FAIL on build 120 (over the search bar, then away from the corner). Fixed in `fa6eb93`; PASS on build 121 in all three browsers | section 10 |
| Chrome end to end: click, Nexus, picker, download | PASS (build 121): 240p MP4, checked with ffprobe | section 10 |
| Brave end to end | PASS (build 121): M4A audio, checked with ffprobe | section 10 |
| Firefox end to end (temporary add-on) | PASS (build 121): 240p MP4, checked with ffprobe | section 10 |
| Firefox: YouTube's interface sounds listed in the panel | FAIL on build 121. Fixed in `22a6a4a`; PASS live with the fixed add-on | section 10 |
| Safari | NOT TESTED: excluded from this QA round | — |

## 1. Isolation: no personal browser profile
Setup:
- Chrome ran with its own throwaway profile in `/tmp/nxqa-chrome`.
- It was started with `NEXUS_DATA_DIR=/tmp/nxqa` and `NEXUS_IPC_NO_LAUNCH=1`. The browser helper (native host) reads both. The first moves its socket into the QA instance's data folder (`/tmp/nxqa/IPC/nexus.sock`). The second stops it from launching the app. See `IPCClient.defaultSocketURL` and `Sources/NexusNativeHost/main.swift`.
- Chrome's profile picker for the user's own profiles appeared. It was closed without choosing a profile, so no personal profile was opened.

| Check | Result | Evidence |
|---|---|---|
| Only the throwaway profile used | PASS: a fresh profile, not signed in to Chrome | log; E1-chrome-qa.png |
| The user's Chrome profiles | PASS: the profile picker was closed without choosing one | log |
| The user's own Chrome, Brave and Firefox | PASS: not used and not changed | log |

The QA Chrome was closed after the check.

## 2. Loading the extension in Chrome 158
Chrome 158 ignored the `--load-extension` switch. Its extension list showed only Google Docs Offline, which comes with Chrome (E2-chrome-extensions.png). So the extension was loaded the way the README tells users to: Developer mode, then **Load unpacked**.

| Check | Result | Evidence |
|---|---|---|
| Developer mode, then Load unpacked | PASS: "Nexus Download Manager 1.0.0" listed; Chrome showed "Extension loaded" | E3-devmode.png, E5-loaded.png |
| The extension ID matches the helper | PASS: `nmnhkajmgppenbhgoeaggdecmedfajkg`. The fixed key in the extension's manifest gives this ID. Nexus writes the same ID into the helper manifest's `allowed_origins` | E5-loaded.png; `ChromeExtensionIdentity.swift`, `NativeHostManifestInstaller.swift` |

## 3. The button on YouTube (before the redesign)
Page: YouTube, "Me at the zoo" (`watch?v=jNQXAC9IVRw`), not signed in to YouTube.

| Check | Result | Evidence |
|---|---|---|
| Detects the video | PASS: the button "Download this video ×" appeared at the player's top-right corner | E6-youtube.png |
| Button look | FAIL: a purple-to-blue gradient pill; the label touches the separator; the × is squeezed | E7-pill-zoom.png |
| Owner's verdict | FAIL: "not professional at all". The owner also reported that "sometimes it breaks" | log |
| Click, panel, hand-off to Nexus | Not reached on build 97 (the test was interrupted). PASS on build 121 | section 10 |

Root cause of the broken look: CSS specificity.
- The reset `.chip button { all: unset }` has specificity (0,1,1).
- `.btn { padding }` and `.x { width }` have (0,1,0), so the reset beat them.
- The button lost its padding, so the label ran into the separator. The × lost its width and shrank to about 9 px.

The fix (`969a52f`) rules this out by construction:
- Every reset sits inside `:where()`, which has zero specificity. A component rule always wins.
- The button and the panel start from `all: initial`. Text styles that a page sets on every element stop at the host.
- A test fails if any reset is written outside `:host` or `:where()`.

## 4. The redesign: design contest
- Three design directions were rendered in headless Chrome on the same test page: **Native HUD**, **Solid brand** and **Light card**. The log records 35 states per direction. Examples: the button on bright, busy and dark video, hover and focus, the panel in light and dark, errors, narrow players and audio players.
- A usage limit stopped the HUD direction and the judging agents before they finished. I judged the renders myself.
- **Light card won**: a white card, a blue download icon, a × that is always visible, panel rows behind icon tiles, and a panel in light and dark.
- From Solid brand I took one idea: the icon-only button for players narrower than 300 px (`cc18899`).
- The button is placed using its real width. Its right edge sits 10 px inside the video.

## 5. The chosen design (build 109)
Final renders, headless Chrome, test page:

| Check | Result | Evidence |
|---|---|---|
| Bright, busy video | PASS: a readable light card; the × is separate from the label | chip-busy.png |
| Dark video | PASS | chip-dark.png |
| Audio player | PASS: "Download this audio" | chip-audio.png |
| Narrow player | PASS: the full label and the × fit | narrow-chip.png |
| Small player (narrower than 300 px) | PASS: icon-only button with its × | narrow-tiny.png |
| Panel, light and dark | PASS: a "Download with Nexus" line with a close button; the video's title under it; a primary row "Download this video"; one "Video – choose quality" row; one row per file with its size; the note "Next, you choose video or audio and the quality in Nexus." | panel-light.png, panel-dark.png |

Tests in `BrowserExtensions/tests/overlay-style.test.mjs`, all passing in build 109:

| Check | Result | Evidence |
|---|---|---|
| A reset can't outrank a component rule | PASS | "resets have zero specificity, so component rules always win" |
| The × is at least 24 × 24 px; the label shortens with "…" instead of overlapping the ×; titles stop at two lines | PASS | "the dismiss control is a comfortable target and nothing in the button wraps" |
| No required motion; the panel follows the system appearance; no external fonts or images | PASS | "no required motion, and the panel follows the system appearance" |
| Right edge 10 px inside the video; stays on screen, also in a 360 px window | PASS | "its real width keeps it inside the video's top-right corner" |
| Small players get the icon-only button, with the same accessible name | PASS | "small players get the icon-only button, with the same accessible name" |

Behavior:

| Check | Result | Evidence |
|---|---|---|
| Light card in the contest harness | PASS: the button drags, and a drag doesn't open the panel. The panel opens with 4 rows and the full title. Escape and the panel's close button close it. The × (26 × 26 px, named "Hide the Nexus download button on this page") hides the button. The button is named "Download this video with Nexus" | behavior-result.json (Light card folder) |
| Release-candidate review | PASS: behavior unchanged (drag, dismiss, hide timer, docked audio button, panel, keyboard, messages) | log |
| Live on YouTube in Chrome, Brave and Firefox | PASS (build 121) | section 10 |
| Owner's acceptance of the new design | Not recorded | — |

## 6. Owner requests: title header, duplicate rows, streaming players
| Check | Result | Evidence |
|---|---|---|
| Panel titled with the video's name | PASS in renders and code: the video's title heads the panel; "Download with Nexus" when the page gives no title | panel-light.png, panel-dark.png; `content-overlay.js`; CHANGELOG |
| The same, live in a browser | PASS: Chrome, Brave and Firefox | section 10 |
| No duplicate "choose quality" rows | PASS (unit test): a stream fetched again with fresh tokens is listed once (the newest). Different rows that would read the same are numbered: "Video 1 – choose quality", "Video 2 – …" | test "Overlay: one row per stream even when it is fetched again with fresh tokens; distinct rows are numbered" |
| The same, live | PASS on YouTube: a single "Download this video" row in each browser | section 10 |
| Players that stream in small pieces (LinkedIn, any site) | PASS (unit tests): the duplicate-row test uses LinkedIn stream addresses; small stream pieces are folded into their stream; a page on any other site goes to the site engine | tests "Overlay: one row per stream…", "U12: small stream-piece MP4s on the stream's own host are folded into the stream", "Site engine: any other site's page qualifies, named sites and media files don't" |
| The same, live on LinkedIn and on another site | NOT TESTED: YouTube only in this round | — |

The Chrome and Firefox extensions use the same overlay script (`BrowserExtensions/shared/content-overlay.js`, copied into each by `build-extensions.sh`).

## 7. Extension tests
| Check | Result | Evidence |
|---|---|---|
| Build 97 (`7aa8b72`) | PASS: 62 of 62 | `dist/backups/release-build97/release-report.txt` |
| Build 109 (`eff0099`) | PASS: 67 of 67, 0 failed | `dist/release/release-report.txt`, `dist/node-test.log` |
| What was added | The 5 overlay style tests (4 in `969a52f`, 1 in `cc18899`). No other test file changed between the two builds | `git diff 7aa8b72..eff0099` |
| Failure handling (unit tests) | PASS: a missing or forbidden helper is told apart from "Nexus is not running"; private windows never send cookies; only the tab's own page goes to the site engine | `dist/node-test.log` |
| Correct address (unit tests) | PASS: video links on YouTube, Dailymotion, Facebook, Instagram and X are recognised; the page's own post keeps its address; in a feed, the post's own link near the player wins | `dist/node-test.log` |
| App side of the hand-off (Swift test) | PASS: "A video page sent on purpose opens the quality picker with the canonical URL and the session" (part of the 694 Swift tests in build 109) | `SiteVideoRoutingTests` |
| CI | PASS: the CI job runs the same extension tests; CI was green on `c5b09d5` and `03fd359` | `.github/workflows/ci.yml`; log |

## 8. Review findings for the overlay
Four adversarial reviewers checked the release candidate. One of them covered the overlay. It found no change in behavior and six minor points. Two of these were there before the redesign.

| Check | Result | Evidence |
|---|---|---|
| Behavior: drag, dismiss, timer, docked audio button, panel, keyboard, messages | PASS: unchanged | log |
| Right-to-left video titles | Minor finding. Fixed in `3c33e03`, with a test | `3c33e03` |
| Forced-colors (high-contrast) mode | Minor finding. Fixed in `3c33e03`, with a test (not checked live in high-contrast mode) | `3c33e03` |
| Pressed state of the primary row | Minor finding. Fixed in `3c33e03`, with a test | `3c33e03` |
| Prefix for the panel's custom CSS properties | Minor finding. Not changed: the properties live inside the closed shadow root, so a page can't collide with them | log |
| The timer that hides the button after hover | Minor finding, older than the redesign. Fixed in `3c33e03`: the timer never moves a button the pointer rests on | `3c33e03` |
| Pages that use CSS zoom | Minor finding, older than the redesign. Not fixed; a known limitation | log |

The round-2 fixes landed in `3c33e03` and are in build 121.

## 9. End-to-end checks for the final build
Planned steps, in each browser. Same isolation as section 1.
1. Load the extension. Chrome and Brave: Developer mode, then Load unpacked. Firefox: `about:debugging`, then Load Temporary Add-on.
2. Open a video page on YouTube, Dailymotion, Facebook, Instagram, X and LinkedIn, and one other site. The button appears.
3. Open the panel. The video's title is the header, and there are no duplicate rows.
4. Choose "Download this video". Nexus opens its picker with the video's own address and its qualities.
5. Pick a quality. The download completes; check the file with ffprobe (journey F1).
6. Failures: Nexus not running, helper not set up, a page without a video. Plain messages and no duplicate entries.
7. The button on a small player and on an audio player, in light and dark.

| Check | Result | Evidence |
|---|---|---|
| Chrome (QA profile) | PASS (build 121) | section 10 |
| Brave | PASS (build 121) | section 10 |
| Firefox, temporary add-on | PASS (build 121) | section 10 |
| Journey F1: browser, Nexus, quality, download | PASS in all three browsers (build 121) | section 10 |

## 10. Build 121: live runs in Chrome, Brave and Firefox
Same isolation as section 1. Each browser used a throwaway profile in `/tmp` and was started with `NEXUS_DATA_DIR=/tmp/nxqa` and `NEXUS_IPC_NO_LAUNCH=1`, so the extension reached the QA instance only. Clicks inside the page were synthetic events sent through the browser's debugging port (Chrome and Brave: DevTools protocol; Firefox: WebDriver BiDi). The Mac's mouse and keyboard were not used. The Nexus picker was driven through Accessibility actions. Page: YouTube, "Me at the zoo" (`watch?v=jNQXAC9IVRw`), not signed in. Screenshots are in the session's `qa2/shots` folder, named `E-b121-*`.

Loading the extension:
- Chrome: the QA profile loads the unpacked extension from the installed app (`/Applications/NexusDownloadManager.app/Contents/Resources/BrowserExtensions/chrome`), as set up with Load unpacked earlier. It was reloaded after build 121 was installed.
- Brave: started with `--load-extension` pointing at the same folder. Brave honours that switch. ID `nmnhkajmgppenbhgoeaggdecmedfajkg`, as in Chrome.
- Firefox: loaded as a temporary add-on with the debugging protocol's `installTemporaryAddon` request, which is what about:debugging's "Load Temporary Add-on" button sends. That avoided a file dialog on the user's screen. ID `nexus-download-manager@nexusdm.app`, matching the helper manifest Nexus installs.

### Button placement on YouTube (found on build 120)
| Check | Result | Evidence |
|---|---|---|
| Build 120: the button over YouTube's search bar | FAIL. YouTube moves a paused `<video>` to `top: -611px` inside its player, which clips it. The button followed the hidden video | log (DevTools measurements) |
| Build 120: the button away from the corner | FAIL. YouTube sizes its player after the page loads, without a scroll or a window resize, so the button kept its first position (measured at left 556, top 90; the corner is at 613, 78) | E-b121-yt-fixed2.png |
| Fix `fa6eb93` | The button anchors on what the player shows: the visible part of the video, or the player when most of the video is clipped away. While shown, it is re-placed whenever that anchor moves. A test uses the measured YouTube numbers | `policy.js` `overlayAnchorRect`; `policy.test.mjs` |
| Chrome, build 121 | PASS: button at left 613, top 78 = the player's top-right corner (player 16–831 × 68–679) minus 10 px | E-b121-yt-121.png |
| Chrome, build 121, YouTube's hidden-video state reproduced (`top: -611px`) | PASS: the button stays at 613, 78 | log |
| Brave, build 121 | PASS: 613, 78 | log |
| Firefox, build 121 | PASS: top-right corner of the player; it followed the player when the page changed width | E-b121-ff-yt.png, E-b121-ff-panel2.png |

### Panel and hand-off
| Check | Result | Evidence |
|---|---|---|
| Panel in Chrome and Brave | PASS: "Download with Nexus", the title "Me at the zoo", one row "Download this video · Video or audio, any quality · YouTube", and the note about choosing in Nexus. No duplicate rows | E-b121-yt-panel.png, E-b121-brave-panel.png |
| Panel in Firefox, build 121 | FAIL: four extra rows, success.mp3, open.mp3, no_input.mp3 and failure.mp3 (YouTube's voice-search sounds) | E-b121-ff-panel.png |
| Cause | On a revisit Firefox first reports a 304 response for each sound, with no size and no type, and then the cached copy (206, 6,167 to 6,953 bytes). Only the 304 was judged, so the small-file filter (under 32 KB) could not apply. Recorded from the add-on's background page | log |
| Fix `22a6a4a` | Only 2xx responses are taken as media. A test covers 304, 404, 302, 200 and 206 | `policy.js` `isMediaResponseStatus`; `policy.test.mjs` |
| Firefox with the fix (add-on from `dist/firefox`), after a revisit | PASS: only "Download this video" | E-b121-ff-panel2.png |
| Nexus opens its picker | PASS in all three browsers: "Download Video", the title, the video's own address, Video / Audio only | log (Accessibility tree) |

### Downloads (journey F1)
| Browser | Choice | Result | Check |
|---|---|---|---|
| Chrome | Video, 240p MP4 (the best this video has; 144p also listed) | PASS: completed, "Me at the zoo [240p] (1).mp4", 635,506 bytes | ffprobe: H.264 320 × 240 and AAC, 19.06 s |
| Brave | Audio only, M4A (AAC ~130k, 309 KB). MP3 (converted, 456 KB) and Opus (252 KB) were also offered | PASS: completed, "Me at the zoo.m4a", 309,157 bytes | ffprobe: AAC, 19.06 s |
| Firefox | Video, 240p MP4 | PASS: completed, "Me at the zoo [240p] (2).mp4", 635,506 bytes | ffprobe: H.264 320 × 240 and AAC, 19.06 s |

The "(1)" and "(2)" suffixes are Nexus keeping an earlier QA file of the same name rather than overwriting it.

Not covered in this section: other sites (Dailymotion, Facebook, Instagram, X, LinkedIn) through the extension; failure messages (Nexus not running, helper missing); the button on small and audio players live; light-appearance pages.

## Open items
- Build 122 carries the Firefox fix into the app bundle. Its Firefox check was done with the same extension files loaded from `dist/firefox`.
- The owner's acceptance of the new design: not recorded yet.
- Extension runs on Dailymotion, Facebook, Instagram, X, LinkedIn and another site; failure messages; small and audio players live. NOT TESTED in this round (the site engine itself was tested through Cmd-N, see 04).

NOT TESTED:
- **Safari.** Excluded from this QA round.
