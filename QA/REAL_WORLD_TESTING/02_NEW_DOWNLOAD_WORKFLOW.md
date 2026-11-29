# New Download (⌘N) workflow report

| | |
|---|---|
| Date | 2026-11-29 |
| Builds covered | GUI tests: build **97** (1.0.0, commit `8c2374e`), installed with `scripts/install-latest.sh` at 11:14:47 (install report `install-20261129-111447.txt`: exactly one Nexus app). Fixes made after the GUI tests: build **109** (`3ea60ad`, marked "dirty" only by a ci.yml edit during packaging; 694 Swift tests, 67 extension tests, 26 release checks passed) and `main` up to `80b0310` (CI green, run 46268635908). These were checked by automated tests only. GUI re-tests: build **120** (`11dd58a`, installed 23:04; QA instance 23:05–23:06). The final builds 121 and 122 change only the browser extension compared with build 120 (`git diff 11dd58a..b7c625e`). |
| Environment | MacBook with Apple silicon, macOS 27.2.1 |
| QA profile | `NEXUS_DATA_DIR=/tmp/nxqa`; downloads saved in `/tmp/nxqa-dl` |
| User data | Untouched. The QA instance used its own data folder. |
| Signing | Ad-hoc. **No Developer ID signing, no notarization.** |
| Sources | QA evidence log of 2026-11-29 (GUI session 11:20–12:00, live engine suite 11:17–11:22), the screenshots named below, git history and the test suite |

Statuses used: **PASS**, **FAIL**, **NOT TESTED**. A FAIL found on build 97 stays FAIL in the results table. Its fix and re-test status are in "Findings and fixes".

## Summary
- ⌘N recognised a video address on all five sites: YouTube, Dailymotion, Facebook, Instagram and X. A YouTube address went all the way to a finished download.
- Invalid text was blocked. A page without a video and an unavailable video each ended in a plain message. Cancel and Escape closed the sheets, with one exception (B7).
- Three findings on build 97:
  - the form for a playlist or channel address showed options that don't apply;
  - the message for invalid text was technical;
  - a link to a file was offered "Find Videos on This Page".
- All three were fixed (`a538827`, refined in `52d009d`) and have unit tests. None has been re-tested in the GUI.
- A fourth finding: Nexus froze when an accessibility client read a sheet that had just shown a message. It was fixed in `1535893`, after build 109.
- The release-candidate review found more address-message and playlist issues. Their fixes (round 2) are in progress.

## Results on build 97 (GUI)
| Check | Result | Evidence |
|---|---|---|
| B1. YouTube video address | **PASS.** The form says "YouTube page: Download shows its video and audio qualities." Probe is disabled. File name reads "Named after the video". Category reads "Automatic (Videos or Music)". There is no Connections row. Download is enabled. | B3-video-url.png (11:22) |
| B2. Dailymotion, Facebook, Instagram and X video addresses | **PASS.** Each address got its own line, for example "Dailymotion page: Download shows…". | QA log. There is no screenshot of these forms. The quality pickers for these sites are reported under criterion D (04_QUALITY_PICKER_ALL_PLATFORMS.md). |
| B3. YouTube address → Download → quality → file | **PASS.** On the fresh QA profile, Download first showed the site-tool install prompt (03_FIRST_TIME_TOOL_INSTALLATION.md). After the install, the picker showed the video's title, "Me at the zoo", as its heading, and two rows: 240p (1 MB) and 144p (641 KB), MP4 · H.264. Download saved "Me at the zoo [240p].mp4" in `/tmp/nxqa-dl/Videos` in about 4 s: H.264 320×240 with AAC, 19.06 s. macOS quarantine flag set, naming Nexus Download Manager. | C2-after-download.png (11:23), D1-picker.png (11:25), QA log (journey F2, also in 06_END_TO_END_DOWNLOAD_TESTING.md) |
| B4. Invalid text ("not a web address") | Blocking **PASS**: Download and Probe are disabled. Wording **FAIL**: the message was "Invalid URL: invalid host" (finding N2). | B7-invalid.png (11:33) |
| B5. Web page without a video (`https://example.com/`) | **PASS.** The form says "A web page with a video or a playlist? Nexus's site engine can read it." and offers **Find Videos on This Page**. Find Videos opened the picker, which said "Couldn't Read This Video — Nexus can't find a video at this address." The picker's Download button was disabled. | B8-plain-page.png, B9-no-video.png (11:33) |
| B6. Unavailable video (`youtube.com/watch?v=aaaaaaaaaaa`) | **PASS.** "Couldn't Read This Video — This video isn't available. It may have been removed or made private, or the link is wrong." Download is disabled. Reload Qualities and Cancel are available. | B4-unavailable.png (11:29) |
| B7. Cancel and Escape | **PASS, with one exception.** The QA log records that Cancel and Escape close the sheets. G3-after-escape.png (11:48) shows the main window with no sheet after Escape. Exception: at 11:30, Escape was pressed on the unavailable-video sheet (B6). The screenshot taken after it is identical to the one taken before it, so the sheet was still open. The log does not record why. A sheet that has just changed to this message is the trigger described in finding N4. | QA log; B5-state.png and B6-after-escape.png (identical, 11:30); G3-after-escape.png (11:48) |
| B8. Channel address (`youtube.com/@NASA/shorts`) | Routing **PASS**: "YouTube playlist: Download lists its videos to choose from." Form **FAIL**: Probe, File name and Connections were still shown (finding N1). Download opened the chooser. It had 42 items, a title filter, Select All and Select None, a quality menu (Best … 480p, default Up to 1080p) and "Folder named after the playlist". Two items at Up to 480p both completed in `Videos/NASA - Shorts/`, numbered 01 and 02 (480×854, 63.5 s and 38.8 s). | QA log; P1-playlist-chooser.png (11:26), P2-two-selected.png (11:27) |
| B9. Link to a file (`http://127.0.0.1:8766/…/Setup.dmg`, local test server) | **FAIL.** The form showed the web-page line and **Find Videos on This Page** for a file (finding N3). | S1-safety-notice.png (11:48) |
| B10. Safety notice for that link | **PASS.** "Be careful with this download", with two reasons: "The connection isn't encrypted (http), so the file could be changed on the way." and "The address is a bare IP address, not a named site." A **Trust 127.0.0.1** button is offered. Download then asked "Download this file anyway?" with **Download Anyway** and **Cancel**. Cancel added no download record. | S1-safety-notice.png, S2-safety-alert.png (11:48); QA log |
| B11. Keyboard in the form | **PASS.** Tab and Shift+Tab move between URL and File name. Escape closes the sheet. Return in the URL field fills in the file name, which is the intended ⌘N behaviour. | QA log (criterion G) |

Note on the test tool. Early in the session the GUI tool's synthetic ⌘N left the Command key held down, so typed text became shortcuts. The tool was fixed (separate key-down and key-up for modifier keys). This was not an app defect. B1-channel-url.png and B2-field-abc.png come from that problem. They are not evidence for any check.

## Engine checks behind ⌘N (live suite, not GUI)
The live suite runs the real, downloaded tools against the live sites, outside the GUI. The 11:17–11:22 run used build 97's engine code. The two-video page was run again after `b7155ac` and `52d009d`.

| Check | Result | Evidence |
|---|---|---|
| Error cases (live test 5: unavailable, private and unsupported content) | **PASS.** 3 cases, each with a plain message. | QA log (live suite, 11:17–11:22) |
| Playlist and channel addresses | **PASS.** The NASA Shorts channel listed 42 entries; entry 1 downloaded (360×640). A one-video channel listed 1 entry; it downloaded (320×240). A Dailymotion playlist listed 360 entries in 11.6 s; entry 1 downloaded (512×288). | QA log |
| Page on another site with two videos (w3schools) | **PASS** after `b7155ac` and `52d009d`. The engine reads the page as a list of 2 entries, which opens the chooser in the app. Both entries downloaded (H.264 320×176, 10.03 s each). The page really shows the same file twice, and the second is no longer taken for a duplicate. In the GUI: **NOT TESTED**. | QA log |

## Findings and fixes
| # | Finding on build 97 | Fix | Commit | Automated test | GUI re-test |
|---|---|---|---|---|---|
| N1 | A playlist or channel address showed Probe, File name and Connections. None of them applies, because the site engine reads the playlist and names the files. | Such an address now gets the form a video page gets:<br>- Probe is disabled and never runs;<br>- File name reads "Named after each video";<br>- Connections, the SHA-256 field and the user name and password are hidden;<br>- Category reads "Automatic (Videos or Music)".<br><br>A watch link that also names a playlist keeps its "whole playlist" choice. | `a538827` | "⌘N: a playlist or channel address is read by the site engine like a video page; only a file is probed" | **PASS** (build 120), partly: "YouTube playlist: Download lists its videos to choose from.", Probe disabled with the help "Playlists are read by the site engine…", File name "Named after each video". Hidden fields and Category were not recorded |
| N2 | Invalid text showed "Invalid URL: invalid host". | Each problem gets a plain message (next section). What Nexus accepts is unchanged. `52d009d` added advice for a host and port typed without https://, for invisible characters, and per-site advice for pages that aren't a video. | `a538827`, `52d009d` | "Add Download explains a rejected address in plain words"; "A turned-down address names its problem for the form; the thrown errors stay the same" | **PASS** (build 120): "not a web address" → "That doesn't look like a web address. Check it, or paste one like https://example.com/file.zip."; `nas:5000/movies/file.mkv` → "Add https:// (or http://) at the start of the address." |
| N3 | A link to a file (Setup.dmg) was offered "Find Videos on This Page". | Not offered for links to files. The form uses the rule the batch sheet already used (`PageLinkExtractor.isFileLink`). | `a538827` | "⌘N: "Find Videos on This Page" is offered for pages on any site, never for a link to a file". It includes a `127.0.0.1:8766/…/Setup.dmg` address like the one in B9. | **PASS** (build 120): no hint and no "Find Videos on This Page" for `http://127.0.0.1:8766/files/Setup.dmg` |
| N4 | Twice in the session, after about 10 minutes, Nexus stopped responding. Its main thread spent minutes at 100% CPU inside one accessibility request. | Root cause: the message view (`EmptyStateView`) used `ContentUnavailableView`. When it appears in a sheet after the sheet's first render, it closes a layout cycle in SwiftUI. That happens when the picker changes from "Reading the video page…" to "Couldn't Read This Video", where B5 and B6 end. The next accessibility request (VoiceOver, a password manager, a window manager) then never returns. The view now uses plain stacks, and a guard test keeps it that way. In a headless harness, 9 of 9 runs hung before the fix, with 4.5 million cycle detections in 20 s. After the fix, the same request takes 2 ms with no cycles. | `1535893` | "Empty state is built without ContentUnavailableView (accessibility hang in sheets)" | **PASS** (build 120): with "Couldn't Read This Video" on screen, three full accessibility walks took about 0.3 s each and Nexus stayed responsive (07, section 7). VoiceOver was not tested end to end. |

The tests for N1–N3 passed in build 109's release run (694 Swift tests, 0 failed). All four tests passed on CI run 46268635908 (`80b0310`) and in the build 121 and 122 release runs (715 Swift tests, 0 failed).

## Address messages in the current code
| What was typed or pasted | Message in the form |
|---|---|
| Nothing | "Type or paste a web address, like https://example.com/file.zip." |
| Text that isn't an address: a word, words with spaces, a malformed host name | "That doesn't look like a web address. Check it, or paste one like https://example.com/file.zip." |
| A magnet link | "That's a magnet link. Use File → Add Magnet Link instead." |
| Another kind of link (for example `mailto:`) | "Nexus can't download “mailto:” links. Use an address that starts with https://, http:// or ftp://." |
| A port outside 1–65535 | "The port in this address must be a number from 1 to 65535." |
| Text longer than 32,768 characters | "That address is too long. Check that you pasted only one address." |
| A host name and port without https:// (`nas:5000/…`) | "Add https:// (or http://) at the start of the address." |
| Invisible characters copied along with the address | "The address contains invisible characters. Type it again, or copy it once more." |
| A page on a named site that is not a video or playlist (search, profile, home page) | "This YouTube address isn't a video or a playlist (for example a search, profile or home page)." It is followed by what to open instead:<br>- YouTube: "Open the video, playlist or channel itself and copy its address."<br>- Dailymotion: "Open the video or playlist itself and copy its address."<br>- other named sites: "Open the video or post itself and copy its address." |

Round 2 (`5868dd7`) narrowed when the "Add https://" advice appears and changed the Facebook advice to "Open the video or reel itself and copy its address." (next section).

## Release-candidate review: open findings that touch ⌘N
An adversarial review of the release candidate found these. They were fixed in round 2, in commits that builds 120–122 contain.

| Finding | Severity | Status |
|---|---|---|
| `.m3u8` and `.mpd` addresses (stream playlists) no longer get "Find Videos on This Page". This is a side effect of fix N3. | Major | Fixed in `5868dd7`. **PASS** (build 120): `https://cdn.example.com/live/stream.m3u8` shows the site-engine hint and "Find Videos on This Page" |
| Address messages, minor cases:<br>- the "Add https://" advice is shown too broadly (for example `tel:12345`);<br>- text in front of an address ("Link: https://…");<br>- addresses that contain a user name (userinfo);<br>- page addresses whose last part contains a dot are taken for file links;<br>- the Facebook advice should say "reel", not "post";<br>- two addresses on two lines. | Minor | Fixed in `5868dd7`, with unit tests. GUI: a dotted page (`https://example.com/news/article.v2`) keeps "Find Videos on This Page" — **PASS** (build 120). The other cases: unit tests only |
| A video listed twice in one YouTube playlist: those entries were fetched by their position on the playlist's address, and every copy failed. | Major | Fixed in `3b254a6`: positions only for entries without a page of their own, fetched from the page. Unit tests and live-suite test 8 (both copies on a page that shows the same video twice). GUI: **NOT TESTED** |
| Playlist positions, minor cases:<br>- a direct media link used as the download source can expire (HLS variants, signed addresses);<br>- empty entries shift the positions;<br>- playlists with more than 1,000 entries. | Minor | Fixed in `3b254a6` (empty entries keep their positions; the address of each entry is its page plus `#item-N`), with unit tests |

## Covered by automated tests only
These ⌘N behaviours have passing unit tests in build 109 and on CI, but were not exercised in the GUI this round.

| Check | Result | Evidence |
|---|---|---|
| A video address typed without https:// (`youtu.be/…`) opens the picker. The folder, priority, speed limit and Start now chosen in ⌘N carry over to the site download. | **PASS** (unit test). GUI: **NOT TESTED**. | "⌘N: an address without https:// opens the picker, the form's choices carry over, a channel page is explained" |
| A YouTube search page gets the "isn't a video or a playlist" message, and Download is disabled. | **PASS** (unit test). GUI: **NOT TESTED**. | Same test |
| A single word ("asdf") is not accepted as an address. | **PASS** (unit test). GUI: **NOT TESTED**. | Same test |
| A watch link that also names a playlist keeps the video form until "whole playlist" is chosen. | **PASS** (unit test). GUI: **NOT TESTED**. | Test for N1 |
| ⌘N never probes a site page over HTTP, and Download hands it to the picker. A file address still opens the normal form. | **PASS** (unit test). | "Opening or pasting a site page shows the picker; ⌘N skips the HTTP probe and hands over on Download" |

## Re-test on the final build
1. Channel address (`youtube.com/@NASA/shorts`): Probe is disabled; File name reads "Named after each video"; Connections, the checksum and the user name and password are hidden; Category reads "Automatic (Videos or Music)"; Download opens the chooser.
2. "not a web address" shows "That doesn't look like a web address…". Also check an empty field, a `magnet:` link, a `mailto:` link, a port of 99999, `nas:5000/file`, and an address pasted with an invisible character.
3. The Setup.dmg link on the local test server: no "Find Videos on This Page"; the safety notice is still shown. In the "Download this file anyway?" alert, Cancel adds no record and Download Anyway downloads the file.
4. `.m3u8` and `.mpd` addresses offer "Find Videos on This Page" again (round 2).
5. The unavailable video, and `example.com` → Find Videos: the message appears, then Escape and Cancel close the sheet. Nexus stays responsive (N4).
6. A YouTube playlist that lists the same video twice: every selected copy downloads (round 2).
7. The five site addresses still show their own lines, and B3 still ends in a finished file.

## Open items
**Not re-tested in the GUI on the final build**
- Steps 1 (hidden fields and Category), 3 (Download Anyway), 5 (Escape and Cancel on the message), 6 (a playlist with the same video twice) and 7 of the list above.

**NOT TESTED**
- **Download Anyway** and **Trust 127.0.0.1** in ⌘N. Only Cancel was used on the single-file safety alert. The batch sheet's Add Anyway was exercised; it is reported with the several-files feature.
- LinkedIn and other-site video addresses in ⌘N. They were not part of this GUI session.
- "Find Videos on This Page" on a page with several videos, in the GUI. It was checked in the engine only.
- The behaviours under "Covered by automated tests only". They have unit tests only.
- VoiceOver. It was not tested end to end. Fix N4 was checked with a headless accessibility harness and a unit test, not with VoiceOver.
