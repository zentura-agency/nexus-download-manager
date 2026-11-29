# First-time site tool installation report

| | |
|---|---|
| Date | 2026-11-29 |
| Builds covered | GUI first-use install: build **97** (1.0.0, commit `8c2374e`), installed with `scripts/install-latest.sh` at 11:14:47 (install report `install-20261129-111447.txt`: exactly one Nexus app). Live engine suite (`NEXUS_LIVE_TESTS=1`): 11:10 and 11:17–11:22, with build 97's engine code. Wording fixes `043c425` and `52d009d`: in build **109** (`3ea60ad`, marked "dirty" only by a ci.yml edit during packaging), checked by automated tests only. Final build: **122** (`b7c625e`): GUI re-check of the prompt and the install, 23:46–23:48; live engine suite on the final code, 23:40–23:45 (9 of 9 passed). |
| Environment | MacBook with Apple silicon, macOS 27.2.1 |
| QA profile | `NEXUS_DATA_DIR=/tmp/nxqa`, with no site tools installed before the test. The live suite works in its own throwaway folder in `/tmp`. |
| User data | Untouched. The QA instance used its own data folder. |
| Signing | Ad-hoc. **No Developer ID signing, no notarization.** |
| Sources | QA evidence log of 2026-11-29, the screenshots named below, git history, the code, the test suite and README.md |

Statuses used: **PASS**, **FAIL**, **NOT TESTED**.

## Summary
- The first-use prompt appeared on the first site download in a QA profile without the tools. It names the three tools and their licenses, and states the checksum check and the size.
- **Install and Continue** downloaded and verified yt-dlp, Deno and ffmpeg. It recorded each archive's SHA-256 and official source address in `state.json`, then went on to the quality picker.
- At 11:10, GitHub's hourly limit for this network was used up. The engine said so plainly, with the time to try again (11:17), and bypassed nothing. At 11:17 the install succeeded.
- Finding T1: the prompt named only five sites. It now also names LinkedIn and "many other sites", and says the tools are kept up to date. The fix has a unit test. GUI re-check on build 122: **PASS** for the site list (see "Build 122 re-check").
- Not tested in the GUI: the automatic retry, closing the window to stop the retries, and the "Waiting for GitHub" screen. GitHub's quota was available during the GUI run. All three have unit tests.

## The first-use prompt (build 97, GUI)
| Check | Result | Evidence |
|---|---|---|
| C1. Prompt appears on first use | **PASS.** In the QA profile without tools: ⌘N, a YouTube address, then Download. The "Download Video" sheet showed **Install site video support** instead of reading the page. Buttons: Cancel and **Install and Continue**. Reload Qualities was disabled. | C1-first-use.png (11:22, the form before Download), C2-after-download.png (11:23) |
| C2. What the prompt says | Content **PASS.** Nexus installs three free tools once, from their official releases:<br>- yt-dlp (the site engine, GPLv3+);<br>- Deno (the JavaScript runtime YouTube needs, MIT);<br>- ffmpeg (joins video and audio, makes MP3, GPL).<br><br>They run as separate programs and are checked against their published checksums before use. About 130 MB. A second line covers site terms, DRM and the browser session.<br><br>Scope **FAIL**: it named only YouTube, Dailymotion, Facebook, Instagram and X (finding T1). | C2-after-download.png |
| C3. Install and Continue | **PASS.** The sheet showed "Downloading and checking yt-dlp, Deno and ffmpeg…", with Cancel available. The tools were installed. `state.json` records each archive's SHA-256 and its official source address. | C3-installing.png (11:23); QA log |
| C4. After the install | **PASS.** The page was read and the quality picker was shown for the same video. The download then completed (02_NEW_DOWNLOAD_WORKFLOW.md, check B3). | D1-picker.png (11:25); QA log |
| C5. Retry | **NOT TESTED** in the GUI. Neither a GitHub limit nor a failed install happened during the GUI run. Both paths have unit tests (below). | — |
| C6. Closing the window stops the retries | **NOT TESTED** in the GUI, for the same reason. Unit test below. | — |
| C7. "Waiting for GitHub" when GitHub limits requests | **NOT TESTED** in the GUI: GitHub's quota was available. The engine side was checked in the live suite (next section). | QA log |

## GitHub rate limit and the live-suite install (engine)
| Check | Result | Evidence |
|---|---|---|
| G1. GitHub's limit used up (11:10) | **PASS.** The first live-suite attempt hit GitHub's limit for unauthenticated requests (0 of 60 left). Nexus reported "GitHub … is limiting requests … Try again after 11:17". There was no bypass. | QA log |
| G2. Install after the limit (11:17) | **PASS.** yt-dlp 2026.11.23, Deno v2.9.8 and ffmpeg (build `sha-1f66e9a690a7`) were installed and verified in 34 s. No quarantine flag on the installed tools. The retry time in the message was right: the run that started at 11:17 installed normally. | QA log |
| G3. Updates and integrity | **PASS.** The nightly yt-dlp 2026.11.24.232653 installed (verified) and read a YouTube page. Rollback returned to 2026.11.23. A tampered yt-dlp was refused, then reinstalled. | QA log |

What the code does with a limit (unchanged since build 97):
- The full message is "GitHub, where the site tools come from, is limiting requests from this network right now. Try again after <time>." It is used only when GitHub's answer (403 or 429) shows a limit: no requests left, or a time to retry. Without a time, it ends "Try again in a few minutes."
- In the pop-up, the same text appears under **Waiting for GitHub**, followed by "Nexus will try again automatically; you can leave this open."
- The pop-up then runs the same, fully verified install again every 60 s, for up to 90 attempts. No check is skipped.
- The installer can only reach GitHub (`api.github.com`, `github.com` and two GitHub download hosts) and `ffmpeg.martin-riedl.de`, over HTTPS, redirects included. There is no other source to fall back to.
- README.md explains the limit under Troubleshooting: 60 requests an hour, shared by every app on the network; leave the window open.

## How the install is checked (code, unchanged since build 97)
- **yt-dlp** (`yt-dlp_macos.zip`, from `yt-dlp/yt-dlp`; nightly from `yt-dlp/yt-dlp-nightly-builds`): the GitHub release must be immutable. The archive's SHA-256 must equal both the API digest and the `SHA2-256SUMS` line.
- **Deno** (`deno-aarch64-apple-darwin.zip`, from `denoland/deno`): the SHA-256 must equal the API digest, and the `.sha256sum` file when there is one. The code signature must be Deno Land's Developer ID (Team ID `2H4KBF436B`).
- **ffmpeg and ffprobe** (`ffmpeg.martin-riedl.de`): the SHA-256 must equal the published `.sha256`. The signature must be valid, with the same Team ID as at the first install.
- Each archive is listed and vetted before `ditto` unpacks it: no paths outside the folder, no escaping symlinks. Executables must contain arm64. Quarantine attributes are removed.
- The new yt-dlp is test-run with the hardened arguments. It must report the expected version and list the options Nexus needs.
- `state.json` is written, then the `current` link is swapped in one step. The previous version is kept for rollback.
- Once per session, before the first run, the active executables are hashed again and compared with `state.json`. A mismatch sets the tool aside. G3 showed this with a tampered yt-dlp.
- Downloads use their own connection: no cookies, no cache.

## Finding T1: the prompt's wording
| | Text |
|---|---|
| Build 97 (C2-after-download.png) | "To download from YouTube, Dailymotion, Facebook, Instagram and X, Nexus installs three free tools once, from their official releases: …" |
| Now (`043c425`, then `52d009d`) | "Nexus needs three free tools to download videos and audio from YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn and many other sites. It installs them once from their official releases and keeps them up to date: …" |

- The rest of the text is unchanged: the three tools and their licenses, the checksum sentence, "About 130 MB" and the terms line.
- The same text appears in **Settings → Site Video**. That tab also offers **Update automatically**, **Check for Updates** and a release channel, which back "keeps them up to date".
- Test: "The install notice names every named site, says other sites use the tools too, and keeps each license". It checks:
  - every named site;
  - "many other sites";
  - "keeps them up to date";
  - each tool's license;
  - "published checksums";
  - "About 130 MB".
- `043c425` also corrected README.md: yt-dlp is GPLv3+ as Nexus installs it. Its own source is Unlicense, but the macOS release includes GPLv3+ code, as yt-dlp's README says.
- The fix is in build 109 and later.

## Build 122 re-check (23:46–23:48)
A fresh throwaway profile (`/tmp/nxqa-first`, no tools), driven through Accessibility.

| Check | Result | Evidence |
|---|---|---|
| ⌘N with a YouTube address, then Download | PASS: "Download Video" opened with "Install site video support" | log |
| The prompt names LinkedIn and other sites | PASS: "Nexus needs three free tools to download videos and audio from YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn and many other sites. …" | Accessibility text |
| The rest of the wording ("keeps them up to date", licenses, checksums, size) | NOT TESTED on this build: the test tool shortens long texts, and the window changed before a screenshot was taken | — |
| Install on the final build | PASS: yt-dlp, Deno and ffmpeg installed; `state.json` records each archive's SHA-256 (ffmpeg also its team ID `KU3N25YGLU`); no quarantine flag; the flow went on to the quality picker (240p). Cancel then closed it without a download | `/tmp/nxqa-first/Tools/state.json`; C-b122-prompt.png |

How the install started: the test did **not** press Install and Continue. To show a window, the test had brought Nexus to the front while the Mac had been idle for about 2 minutes. The Mac's input-idle time then showed new input, and the next capture showed "Downloading and checking yt-dlp, Deno and ffmpeg…". Most likely the user's own click or key press reached the Nexus window. GUI testing was stopped at that point. The install only wrote to the throwaway profile and used Nexus's normal checks.

## Automated coverage (unit tests)
| Check | Result | Evidence |
|---|---|---|
| Nothing runs before the user agrees. Install installs all three tools, then reads the page. | **PASS** | "Without the tools the picker asks first; Install installs all three and then reads the page" |
| GitHub limit: the picker shows the waiting state and retries the full, verified install. In the test it succeeds on attempt 3, then continues. | **PASS** | "GitHub rate limit: the picker waits and retries the full, verified install, then continues" |
| Closing the pop-up stops the retries: at most one more attempt after closing. The sheet cancels the install when it closes. | **PASS** | Same test, second part |
| A failed install offers Try Again, which runs the verified install again. The screen is titled "Couldn't Install Site Video Support". | **PASS** | "A failed install says so and offers Try Again, which runs the verified install again" |
| An install that stopped after yt-dlp asks again and installs the rest. | **PASS** | "An install that stopped after yt-dlp asks again and installs the rest before reading the page" |
| The limit message includes the time to try again. A 403 with requests left, or a 404, is not called a limit. | **PASS** | `plainMessageWithTheTimeToRetry` |
| The prompt's wording (T1). | **PASS** | "The install notice names every named site, says other sites use the tools too, and keeps each license" |

All of these passed in build 109's release run (694 Swift tests, 0 failed) and on CI run 46268635908 (`80b0310`). All but the wording test were already in build 97, whose release run passed 685 tests.

## Note: the waiting and failure screens use the message view that froze
"Waiting for GitHub" and "Couldn't Install Site Video Support" are drawn with the same message view (`EmptyStateView`) as "Couldn't Read This Video". They also appear in the sheet after its first render. That is the pattern behind the accessibility freeze fixed in `1535893` (02_NEW_DOWNLOAD_WORKFLOW.md, finding N4). The fix changes that view, so it covers these screens too. They were never shown in the GUI, so they belong in the final-build check.

## Re-test on the final build
1. A fresh QA profile without tools: ⌘N, a YouTube address, Download. The prompt shows the new wording (LinkedIn, "many other sites", "keeps them up to date"). Check Settings → Site Video too.
2. Install and Continue: `state.json` lists each SHA-256 and source address, then the picker appears. Repeat this on the final build because the installer unpacks archives and tests yt-dlp through `ChildProcess`. `ChildProcess` was rewritten in `52d009d`, after build 97, and round 2 changes it again (a bound on a child process that keeps writing).
3. Cancel on the prompt: nothing is installed. Cancel during the install: the install stops.
4. "Waiting for GitHub": use up this network's 60 unauthenticated GitHub requests for the hour, then start the install. Expected:
   - the screen shows GitHub's message and "Nexus will try again automatically; you can leave this open.";
   - after the reset, the install continues by itself.
5. Close the pop-up while it waits: no further install attempts are made (watch with a network monitor).
6. If a failed install can be produced, for example by dropping the network during the download: "Couldn't Install Site Video Support" appears, and Try Again installs.

## Open items
**NOT TESTED**
- The full prompt text in Settings → Site Video on the final build.
- C5, automatic retry after a GitHub limit, and Try Again after a failed install, in the GUI. No limit and no failure occurred during the GUI run. Unit tests only.
- C6, closing the window stops the retries. The retry loop never started in the GUI. Unit test only.
- C7, the "Waiting for GitHub" screen. GitHub's quota was available during the GUI run. The engine's message was verified in the live suite (G1).
- Cancel on the prompt, and Cancel during the install. Not exercised.
- Settings → Site Video: Install, Install Missing Components, Check for Updates, Update automatically, the release channel, roll back and remove. Not exercised in the GUI. The engine's update, rollback and tamper checks passed in the live suite (G3).
- Two installs at once (the pop-up and Settings). CHANGELOG.md lists a fix; it was not exercised.
- VoiceOver. It was not tested end to end.
