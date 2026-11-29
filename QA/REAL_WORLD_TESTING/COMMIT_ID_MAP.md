# Commit ID map (history rewrite of 2026-11-30)

On 2026-11-30 the repository history was rewritten to replace a personal e-mail address in the commit author and committer fields with GitHub's private noreply address. Nothing else changed: every commit has the same files, message and date, but a new commit ID.

Reports in this repository use the new IDs. Artifacts made before the rewrite (for example each build's `release-report.txt`, and the binaries of release v1.0.0) still record the old ones. The release v1.0.0 was built from old `b7c625e`, which is new `22a6a4a`; the tag `v1.0.0` points to `22a6a4a`.

| Old ID | New ID | Commit |
|---|---|---|
| `0059a80` | `4c23e91` | CI: skip build and tests for documentation-only changes (#2) |
| `3e61db5` | `6438991` | QA reports for 1.0.0 and a user-friendly README (#1) |
| `6b00e8b` | `298f731` | CI: rate limiter and database speed tests run alone |
| `b7c625e` | `22a6a4a` | Extensions: a 304 revalidation is not media |
| `1e128ad` | `fa6eb93` | Overlay: anchor on what the player shows and follow it when it moves |
| `11dd58a` | `3c33e03` | Overlay: right-to-left titles, high-contrast edge, pressed main row, hovered button stays put |
| `5868dd7` | `813f2e6` | New Download: Find Videos for streams and dotted pages; address advice that fits the text |
| `3b254a6` | `64ecd5a` | Playlist positions only for videos without a page of their own, downloaded from the page |
| `c6c3465` | `2457a3c` | Site engine: a leftover process can't hold a run open; the last line arrives before run() returns |
| `80b0310` | `03fd359` | CI: repeat the main test run once when it fails |
| `1535893` | `f4fb9c6` | Fix a freeze when an accessibility client reads a sheet that just showed a message |
| `b2d075b` | `bf5ddfa` | Docs: builds need Swift 6.3 (Xcode 26) or later, as CI now shows |
| `cc1ba66` | `c5b09d5` | CI: the strict streaming test reports without blocking on GitHub's runner |
| `3989941` | `bf20912` | CI: each timing-sensitive test gets its own step |
| `5ae469c` | `7b0c88b` | Tests: B35 waits until the pool is shared instead of a fixed 2 s |
| `0c935a8` | `1976366` | CI: run the two timing-sensitive tests alone |
| `3ea60ad` | `eff0099` | Changelog: the overlay redesign ships in 1.0.0 |
| `98b1bdf` | `cc18899` | Overlay: icon-only button on small players |
| `3517daf` | `969a52f` | Overlay: light-card download button and panel; the × is no longer squeezed |
| `52d009d` | `329c2a0` | Engine output is never lost; playlist items on shared pages download the right video; clearer messages |
| `a538827` | `b58f20e` | New Download: playlist form like a video page, no Find Videos for file links, plain address messages |
| `b7155ac` | `1b14e5b` | Live tests: a page with several videos downloads its first one the chooser's way |
| `043c425` | `40c5c36` | Site video copy: install notice covers LinkedIn and other sites; correct yt-dlp license |
| `a171c23` | `01309bc` | Tests build on Swift 6.3: type the buffer in randomBytes |
| `bccfdce` | `b7b447b` | Build on Swift 6.3: avoid a compiler crash and a concurrency warning |
| `53f0938` | `3d7dcb7` | Build on Swift 6.3 (Xcode 26): a local no longer shadows the function it calls |
| `88c171d` | `9647084` | Live tests: playlists and channels, any-site pages; README: all keyboard shortcuts |
| `4a2173c` | `c8c9e59` | make-appcast: run the notes converter from a file (bash 3.2 misread the heredoc) |
| `8c2374e` | `7aa8b72` | Updates: Check Now works with automatic checks off |
| `c3e015a` | `5507f1a` | Release docs: first public 1.0.0, current release notes, macOS 15 first-launch steps, readable update notes |
| `d6fcfa1` | `d23037c` | Publishing: MIT license, user guide README, contribution and security policies, PR and issue templates, CODEOWNERS, CI; release and update procedure |
| `2389928` | `b0b0a6e` | Updates: Sparkle feed from the newest GitHub release; signed appcast generator |
| `4ac45c1` | `6e3d5e2` | Playlists and any-site videos, several files from a folder page, download safety checks |
| `9e71574` | `1ffac6c` | Extension: redesigned in-page panel (video title header, one pill button, always on screen), no duplicate streams, LinkedIn, any-site video button, playlist button |
| `f4b4af1` | `23f5a7d` | Extension: private windows never send cookies; the video button sends the right page; exact video-page rules shared with the app |
| `b7b87e8` | `4641c43` | Site videos: fixes from the Build 86 review (16 + 5 findings), with regression tests |
| `9ca5e63` | `9ed57ef` | install-latest.sh: an archive matches on content whatever the bundle's folder name; installer regression tests |
| `d8b77e3` | `8260e9a` | Docs: single installed build policy and install-latest.sh steps |
| `b128dc2` | `8d1fe9c` | Single installed build: scripts/install-latest.sh installs every build safely and leaves exactly one Nexus app |
| `74c63b6` | `09bf45f` | Site videos: wait for GitHub's rate limit and retry the fully verified install (never skip a check); readable shortened addresses (no '?%E2%80%A6'); site pages show their canonical address |
| `f855ac5` | `3ee442e` | Site video real-world test report (build 84); earlier final QA reports |
| `0a8d9af` | `a05a1e2` | Site tools: resolve the ffmpeg 'latest' build with a one-byte GET (the server answers HEAD with 404 for many User-Agents; found in live testing) |
| `109f66a` | `39caf36` | Site videos: fixes found in live testing |
| `6f7a997` | `f65f93f` | Site tools: plain message when GitHub rate-limits this network (found in live testing); live site test suite (NEXUS_LIVE_TESTS=1, throwaway folder) |
| `5bb3da4` | `28fcba8` | Site videos: fixes from the independent security and correctness reviews |
| `a7ec82f` | `ac2d58d` | Site videos: YouTube, Dailymotion, Facebook, Instagram and X video and audio via a separately installed, verified yt-dlp (plus Deno and ffmpeg) |
| `30946e7` | `4f65366` | K5 final review: only regular apps become the keyboard restore target (not clipboard managers/launchers); sheets on the main window count as moving on (judged by the sheet chain's root); the close-time check ignores a window AppKit made key after a pop-up closed; the Return guard arms only when a pop-up first gets the keyboard and always ignores a held (repeating) Return |
| `57a1b4d` | `35be20b` | K5 second review: keep both 'moved on' signals (input in a regular Nexus window while the pop-up is open, and the close-time key window); panels, sheets and the menu-bar window don't count; app switches while a pop-up is open update the restore target; the 0.6 s Return/Enter guard moves to PromptPanel so it covers every pop-up and is timed from when the pop-up gets the keyboard |
| `91beb06` | `fdcd929` | K5 review fixes: keyboard goes back to the most recent other app when pop-ups from two apps overlap; 'moved on to a Nexus window' is tracked while the pop-up is open (the closing pop-up is always key); Return can't confirm a pop-up within 0.6 s of it appearing |
| `c5bc81a` | `3015b7a` | L3: dialog secondary text (paths, hints, notes) uses an AA colour (#666666 light / #9E9E9E dark, ≥4.7:1) instead of 50% secondaryLabelColor (measured ~3.1:1 on light form rows); qa-install refuses to replace the app when an open dialog blocked Quit |
| `0e39cc6` | `448f107` | W5: download list fits every window size: table padding accounted for (12 pt sideways scroller at 900 pt), Size/Status hide when the Details panel leaves ~330 pt, Name takes the exact remaining width (was left at ~115 pt with empty space at 1440 pt) |
| `7dd817e` | `cf5c864` | K5: Return in the browser pop-up's prefilled URL field starts the download (the field's submit handler swallowed it) |
| `380a140` | `fb4e973` | K5: pop-ups opened from a browser capture take the keyboard (panel ordered onto the current Space first, then Nexus activates) and give it back to the browser when the last pop-up closes; W4: download list hides Date Added, Category, ETA, Speed (in that order) instead of scrolling sideways when the Details panel leaves too little width |
| `8788e00` | `b7b9f9b` | QA: final outstanding QA reports (network, keyboard, minimum window, light mode, Safari) and summary; build 71 DMG |
| `f9f97ad` | `9c92895` | W3: download list column widths follow the available width (min..ideal), so all eight columns fit the minimum window |
| `c8676da` | `e8c8ee4` | Fix W3: download list scrolled sideways at the minimum window (columns needed 776pt of 670pt); minimum widths now fit all eight columns |
| `296ef53` | `629e64d` | Fix K4 root cause: AppDelegate.route always called showMainWindow after a nexusdm:// link, taking the keyboard from the pop-up it had just opened; the main window now comes forward only when no pop-up opened |
| `4f0c9ef` | `769f5fd` | Fix K4: download pop-ups lost the keyboard to the main window when Nexus became active (nexusdm:// links); the newest prompt takes key focus back |
| `43bdee6` | `3812dc5` | Outstanding QA fixes: offline handling (N1-N4), keyboard paths (K1-K3), selected-row and popup contrast (L1-L2), min-width layouts (W1-W2) |
| `c42acb4` | `b4a115d` | QA: Build 50 reports and final acceptance (build 65 DMG) |
| `e4451fb` | `c8e2b26` | U12: X lists stream-piece MP4s (HXg…mp4, 79–169 KB) next to its HLS stream; fold them into the stream |
| `6b51538` | `cfc1116` | Fix B36: downloads whose name is at the 255-byte limit failed (temporary .nexuspart name too long; X post as title) |
| `5f1baa6` | `d862256` | Test cleanup: B35 test cancels only unfinished downloads |
| `aff0079` | `f8d21b9` | Fix B35: under a crowded connection pool the first downloads kept most connections (118 vs 27 KB/s); each download now holds at most its fair share |
| `1fdac09` | `a79ccca` | U11: honest message for playing MediaSource players with nothing downloadable (Facebook, Instagram) |
| `051ac22` | `e5e2cf5` | U10: long post titles (X uses the whole post as the page title) are shortened and links removed for file names |
| `3adf84a` | `31453ee` | U9: bitrate column too narrow for 5-digit kbps |
| `29ced6e` | `c77d451` | Fix B33: speed limits (global and per-download) were ignored by HLS/DASH downloads |
| `4fbf571` | `8011f30` | Fix B32 (title text before '/' or ':' was dropped from media file names) and U8 (clicked player's own file listed first when no stream is offered) |
| `f0b35f4` | `70022db` | Fix B31: in-page download button invisible on Reddit (page CSS hides undefined custom elements); host styles forced with !important |
| `d29a929` | `70bf2bf` | Fix B30 (a lowered limit kept every running download going, so '4 at a time' showed 8 running) and U7 (queue line said '8 waiting' while all 8 were downloading) |
| `348568a` | `7c2f19c` | Fix B29: list showed finished downloads as queued (add screens overwrote newer engine state with the add call's snapshot) |
| `50de86f` | `3ce1137` | Fix B28: Downloads > Remove Selected (⌘⌫) acted on a download selection hidden behind the Dashboard and removed several entries without confirmation; list commands now use only the list on screen, and removing several entries asks first |
| `e83baf4` | `1cab6a4` | Fix U2 (explain the effective simultaneous-download limit and which setting caps it), U6 (media named after the post/Open Graph/structured title before the tab title); Recent Activity: select (click, ⌘, ⇧), Remove Selected, Clear All, context-menu Remove |
| `3ab517c` | `2b57621` | QA: correct stale rows in platform table and checklist |
| `a8f3adb` | `ccd8a41` | QA: Build 37 reports, final acceptance (build 49 DMG) |
| `05ec86e` | `ce80680` | U5: live broadcasts explained in plain words instead of 'Couldn't Inspect Media / Unsupported: live streams' |
| `467e70a` | `a751d45` | U4: disk-space error shows readable sizes and what to do |
| `a07eb0b` | `01401f5` | Fix B27: late downloads starved at 0% while earlier ones held every connection slot; a download with 2+ connections yields one while another waits for its first |
| `9c64edf` | `52fb8c0` | Tests: disk full on a real 20 MB volume, read-only and protected destinations, missing folder creation |
| `fc51f71` | `703c367` | Fix B25 (new download's size check waited forever while other downloads filled the host's connections), B26 (Mac idle-slept during downloads), U3 (folder picker opened behind the download pop-up) |
| `304cb7f` | `a6b20c3` | Fix B24: raising a queue's 'at a time' limit did not start waiting downloads until restart (engine cached queues) |
| `9f38628` | `1c778b6` | Fix B22 (download stuck forever when a server always cuts the body short) and B23 (429/503/500 at the start of a download failed without any retry) |
| `133f1ed` | `6d25856` | Fix B21: single-quality stream window showed 'Stream' with empty columns; label 'One quality only' and explain how to choose a quality |
| `aae254b` | `e6e9fab` | Fix B20: per-quality HLS playlists listed as identical entries; classify playlists by content (#EXT-X-STREAM-INF) and fold them into the master |
| `95d6a92` | `c20db68` | B19: in-page download button shows for the main player on every page load, can be dragged and closed (until the next load) |
| `dcebefb` | `36fbda4` | Fix B17 (media files named after the playlist, e.g. 'hls [1080p].ts', instead of the page title) and B18 (confusing labels); toolchain fix for unsigned debug test executables |
| `5e93012` | `c917d2e` | Build 37: universal media detection signals, iframe players, resource-timing manifests (Safari), ad/segment filtering, Download all media; fix U1 list scroller |
| `151c31e` | `13e5a21` | QA: streaming, performance, security, UI and final acceptance reports; build history to 36 |
| `2ce5aa2` | `a96477c` | Fix B15 (media pop-up shows 3,840×2,160 / 14,998 kbps) and B16 (batch add reports rejected links instead of a plain success) |
| `dce9e09` | `4300978` | Fix B14: B8 noise filter dropped small HLS/DASH manifests; apply it to direct files only |
| `7b6c6a1` | `52a0df6` | Fix B13 (MediaSource segments listed as videos, manifest pushed out), B10 in-page panel, B4 media table scroller |
| `9f37391` | `29df94e` | Fix B10 (same file listed per mirror URL), B11 (long media names hide Download button), B12 (players inside shadow DOM not found); hide contradictory hint next to site notice |
| `1f34230` | `065e5ac` | Fix B8 (UI sound effects listed as page media) and B9 (no explanation on YouTube's protected stream) |
| `603622e` | `ffc5b6a` | QA: real-world testing records (Chrome, Firefox, Safari, Brave; B1–B7) |
| `b278f75` | `595ed7b` | Fix B7: Chromium takeover in onDeterminingFilename so no stale Save As dialog remains when 'Ask where to save' is on |
| `c38c974` | `ab8a496` | B4 follow-up (media table fits panel), B6 (explain Local Network permission) |
| `2b15a92` | `82539a3` | Fix B5 (media list lost when MV3 service worker suspends; cache-hit detection), B3 (direct media size), B4 (media table overflow) |
| `b512a8b` | `3d9d891` | Fix: download pop-up shows over full-screen browsers (non-activating all-Spaces panel); extension popup row spacing |
| `2024d16` | `0b33c31` | Extensions (found in live Chrome testing): pause before takeover to avoid duplicates, required host access for stream detection, detached-audio playback hook, keep open panel from retargeting |
| `edb3ea7` | `992c07f` | Smoke test never touches browser profiles; URL-scheme batches need confirmation; module docs |
| `e8ad40e` | `6afabad` | Browser auto-integration for all Chromium/Firefox browsers, profile discovery, IDM-style download/media pop-ups, in-page video/audio button, quarantine marking, scheduler torrent limits; docs |
| `9ba93e0` | `6179b78` | Release: accurate test totals, SIGPIPE-safe signature check; README, CHANGELOG, ROADMAP |
| `332fef5` | `8323ab3` | Release scripts: ad-hoc library-validation fix, exit-code-safe logging, test retry wrapper |
| `1d44b0b` | `eaf0c1c` | App composition root: dependency container, lifecycle, URL routing, Sparkle wrapper, smoke test |
| `ab09d0d` | `db45fb5` | nexus-bench: HTTP throughput (with per-connection throttle) and database benchmarks |
| `e1a85fe` | `7a24589` | Download engine: multi-connection HTTP coordinator, queues, recovery, scheduler, FTP/media paths, tests |
| `0e92591` | `2d550e7` | Merge branch 'wt/ui' |
| `a12e1fd` | `9a4db48` | Merge branch 'wt/browser' |
| `bd8f5b5` | `105b20c` | Merge branch 'wt/media' |
| `598dbb5` | `7eb1933` | Merge branch 'wt/torrent' |
| `ff05d3c` | `ddeff9c` | Merge branch 'wt/networking' |
| `c1ea8fc` | `cfb8a78` | networking: HTTP/FTP clients, secrets, file system services, ZIP extractor, test support |
| `a72c569` | `b01c5f3` | NexusUI: SwiftUI app shell, screens, design system and tests |
| `00c6008` | `229ae95` | torrent: libtorrent C bridge, NexusTorrent engine (TorrentManager), LocalTracker and loopback swarm tests |
| `c7f35cb` | `efb86ba` | browser: native messaging bridge, IPC server/client, native host, Chrome/Firefox/Safari extensions |
| `34cb379` | `7de9d2b` | NexusMedia: HLS/DASH detection, parsing, segmented download, muxing and request builder |
| `e581ce4` | `0091eda` | Merge branch 'wt/persistence' |
| `cb8eeb9` | `d51efbe` | docs: build/release and development guides |
| `b92b244` | `ba1bcae` | Persistence: GRDB schema v1, repositories, maintenance service, benchmark, tests |
| `43e4109` | `4d17791` | docs: architecture overview and ADRs |
| `da0d7b1` | `274b42a` | Release tooling: asset generator, Info.plist, entitlements, build/release/verify scripts, Sparkle dependency, install docs |
| `56e50fc` | `fd26ac7` | gitignore: also ignore Vendor/libtorrent symlink |
| `479a4bc` | `ee0265b` | Core: unit tests; fix Content-Range sign parsing, rate limiter precision, null seed limits, host validation |
| `f4f8fe8` | `a1e6358` | Foundation: package manifest, NexusCore domain contracts, vendor build script |
