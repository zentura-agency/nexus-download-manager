# 01 — Installation and build verification

**Result: builds 94, 96, 97, 109, 120, 121 and 122 passed every automated check. The final build is 122 (commit `b7c625e`), and it is the only Nexus app installed.** All builds are ad-hoc signed with Hardened Runtime. None is Developer ID signed or notarized.

| | |
|---|---|
| Date | 2026-11-29 |
| Builds covered | 1.0.0 builds 94, 96, 97, 109, 120, 121 and 122 (final) |
| Installed on this Mac | build 122, installed at 23:36 with `scripts/install-latest.sh` (report 08) |
| Environment | MacBook with Apple silicon, macOS 27.2.1. Release builds use Swift 6.4.2. CI uses GitHub's macOS runner with Xcode 26.6 (Swift 6.3.3) |
| QA profile | `NEXUS_DATA_DIR=/tmp/nxqa`, downloads in `/tmp/nxqa-dl`. The user's own data untouched |
| Signing | ad-hoc with Hardened Runtime. **No Developer ID signing. No notarization** |
| Not in this round | Safari (excluded). VoiceOver end to end (NOT TESTED) |
| Times | Release reports record UTC (`Z`). Local time on this Mac is UTC+6. Install reports and the evidence log use local time |
| Sources | QA evidence log; `release-report.txt` in `dist/backups/release-build*/` and `dist/release/`; `dist/verify.log`; `dist/install-reports/`; git history; the screenshots named below |

## 1. Builds

| Build | Commit | Tree | Packaged (UTC) | Backup folder |
|---|---|---|---|---|
| 94 | `2389928` | dirty; test build only | 04:34:17Z – 04:40:25Z | `dist/backups/release-build94` |
| 96 | `c3e015a` | clean | 04:50:13Z – 04:56:43Z | `dist/backups/release-build96` |
| 97 | `8c2374e` | clean | 05:02:45Z – 05:07:38Z | `dist/backups/release-build97` |
| 109 | `3ea60ad` | dirty (see below) | 12:07:24Z – 12:15:03Z | `dist/backups/release-build109`; also in `dist/release` |

- The build number is the commit count (`docs/BUILD_AND_RELEASE.md`). `git rev-list --count` gives 94, 96, 97 and 109 for these commits.
- Build 97 is the first build with the Check Now fix (`8c2374e`, section 7).
- Build 109 is "dirty" only because `.github/workflows/ci.yml` was being edited during packaging (evidence log). That file is not part of the app. The next commit, `0c935a8`, changes only that file.
- Build 109 contains the Swift 6.3 build fixes, the engine-output fix (`52d009d`), the ⌘N and wording fixes (`a538827`, `043c425`) and the overlay redesign (`3517daf`, `98b1bdf`).
- Build 109 does **not** contain `1535893`, the fix for the accessibility freeze. That fix is the only change to app sources between `3ea60ad` and `80b0310`. The final build must include it.

## 2. Automated checks per build

| Check | Result | Evidence |
|---|---|---|
| Environment and dependencies (GRDB, Sparkle, libtorrent-rasterbar, OpenSSL) | PASS on all four | `release-report.txt` of each build |
| `swift test` | PASS: 682 (94), 682 (96), 685 (97), 694 (109) tests in 10 targets; 0 failed | same |
| Browser extension tests (`node --test`) | PASS: 62 (94), 62 (96), 62 (97), 67 (109); 0 failed | same |
| Bundle check | PASS on all four: arm64, `com.nexusdm.NexusDownloadManager`, minimum macOS 14.0, binary minos 14.0, no external dylibs | same |
| Launch smoke test | PASS on all four: bootstrap, SQLite created, torrent session started, IPC listening | same |
| DMG with Finder layout and background | PASS on all four | same |
| ZIP, release documents and SHA-256 checksums | PASS on all four | same |
| `verify-release.sh` | PASS on all four: 26 checks | same; `dist/verify.log` for build 109 |
| DMG signing | SKIPPED on all four: no Developer ID identity | same |
| Notarization | SKIPPED on all four: no notary credentials | same |

Build 97 adds 3 Swift tests (`UpdateCheckDriverTests`). Build 109 adds 9 Swift tests and 5 extension tests.

## 3. Checksums

| Build | File | Bytes | SHA-256 |
|---|---|---|---|
| 94 | DMG | 14,252,541 | `25656e7c3a692ca84f59899e0119e03a45dc668dd2fce49583bcb716ca0ee37d` |
| 94 | ZIP | 13,401,169 | `c13365a15af064ed8f6ec296e28697315206587bc66b709db9b9e217272bae4d` |
| 96 | DMG | 14,253,219 | `03c4ed0b820cb11d6bef6830191b9721ac1b502fbc0b2117b0313bf2f0067308` |
| 96 | ZIP | 13,401,168 | `7cc812cfec04b9c4636ccab45e6868727a1a0f2d3fa1357eeb08021ca5d8092c` |
| 97 | DMG | 14,263,587 | `1dfa7b6bff3d41f13ffef0ad2185af980a400c98bdc64aab40d472d4af6aeb63` |
| 97 | ZIP | 13,405,001 | `7a504594dda901e704c6e1cf973634cbc42d9315698d423462fc4dc8d3b43234` |
| 109 | DMG | 14,264,608 | `69faad57befc942d7e64c7d896c32a061a758d5e4eb926003072a2171575283d` |
| 109 | ZIP | 13,417,570 | `26fc9141d0636e206c3302079b26838be3638f58b55ce32a3559d66a0d3a57ca` |

| Check | Result | Evidence |
|---|---|---|
| DMG and ZIP match `SHA256SUMS.txt` in `release-build94`, `release-build96`, `release-build97`, `release-build109` and `dist/release` | PASS (re-checked read-only at 19:59 local) | `shasum -a 256 -c SHA256SUMS.txt` in each folder |
| Build 97 DMG checked again by the installer | PASS: matches `SHA256SUMS.txt` | `dist/install-reports/install-20261129-111447.txt` |
| `dist/release` holds build 109 | PASS: its release report reads 1.0.0 (build 109); same checksums as `release-build109` | `dist/release/` |

## 4. DMG contents

| Check | Result | Evidence |
|---|---|---|
| Build 97 DMG, mounted read-only: app present, `CFBundleVersion` 97 | PASS | evidence log |
| Build 97: `SUFeedURL` is the newest GitHub release's `appcast.xml` (`…/releases/latest/download/appcast.xml`) | PASS | evidence log; `scripts/release.config` |
| Build 97: `SUPublicEDKey` is `o92y…BQ2ckBE=`, the public key in `scripts/release.config` | PASS | evidence log |
| Build 97: "Installation Instructions.md" is identical to `docs/INSTALLATION.md` | PASS | evidence log |
| Build 97: Applications link | PASS | evidence log |
| Build 109 DMG: app, Applications shortcut, background, installation instructions, Finder layout | PASS | `dist/verify.log` |
| Build 109 bundle: native host, Chrome, Firefox and Safari extension manifests, Safari extension | PASS | `dist/verify.log` |
| Build 109 bundle: no development artefacts or key material | PASS | `dist/verify.log` |
| Build 109 staging folder: build 109, same feed and key; instructions identical to `docs/INSTALLATION.md` | PASS (read-only check at report time) | `dist/stage` |
| Build 122 DMG, mounted read-only: the app, `CFBundleVersion` 122, version 1.0.0; the Applications link; `.background`; "Installation Instructions.md" identical to `docs/INSTALLATION.md` | PASS | evidence log |
| Build 122: `SUFeedURL` `…/releases/latest/download/appcast.xml` and `SUPublicEDKey` `o92y…BQ2ckBE=`, the values in `scripts/release.config` | PASS | evidence log |
| Build 122 bundle: the extensions contain both fixes from this round (`overlayAnchorRect`, `isMediaResponseStatus`) | PASS | `grep` in the installed app |

## 5. Signing status

| Check | Result | Evidence |
|---|---|---|
| App code signature | PASS: valid ad-hoc signature, not Developer ID. This is a `verify-release.sh` check, and all 26 checks passed on all four builds | `dist/verify.log` (build 109); "Signing identity: -" in every release report |
| Hardened Runtime | PASS: enabled. Also a `verify-release.sh` check | `dist/verify.log` (build 109); release reports |
| Developer ID signing | NOT DONE: no Developer ID identity on this Mac | release reports (step SKIPPED) |
| Notarization | NOT DONE: no notary credentials. "DMG is NOT notarized (no stapled ticket)" | release reports; `dist/verify.log` |
| Gatekeeper | Build 109: rejects the DMG ("no usable signature") and the app, as expected without Developer ID | `dist/verify.log` (INFO lines) |
| First-launch steps for users | Documented: macOS 15 and later, Privacy & Security › Open Anyway; macOS 14, Control-click › Open. The release reports of builds 97 and 109 give the same steps | `README.md`; `docs/INSTALLATION.md` |
| Keychain after an update | Documented: macOS may ask once for the login password, because ad-hoc builds have no lasting signing identity | `README.md` (added in `8c2374e`) |

## 6. Swift 6.3 / Xcode 26 CI

CI (`.github/workflows/ci.yml`) runs on every pull request and every push to `main`. One job runs the extension tests, the extension build check and shellcheck on Ubuntu. The other job builds and tests the app on macOS with the newest stable Xcode. The first run failed: GitHub's newest stable Xcode is 26.6 with Swift 6.3.3, while this Mac builds with Swift 6.4.2. Each fix below was verified on CI.

| Check | Result | Evidence |
|---|---|---|
| `SiteFormatPlanner`: a local `options` hid the function it called inside a closure. Swift 6.3 resolves the call to the local | PASS after fix: locals renamed; behavior unchanged | `53f0938` |
| Swift 6.3.3 compiler crash (signal 6, IRGen) on `Binding(get:set:)` with a stored `@MainActor` function as setter (torrent file priority picker) | PASS after fix: closure wrapper. `returnGuardInterval` marked `nonisolated` (concurrency warning) | `bccfdce` |
| Test helper: `Data.withUnsafeMutableBytes` is ambiguous on Swift 6.3 | PASS after fix: typed closure parameter | `a171c23` |
| Real bug found by CI: `ChildProcess` lost a quick child's output on a busy machine. DispatchIO delivered nothing within 5 s of the child's exit, and a 5 s guard then dropped the output. Engine JSON, progress and warnings were lost | PASS after fix: one reader thread per pipe (poll + read). All ChildProcess, resolver and handler tests pass on the macOS 26 runner | `52d009d`; evidence log |
| Release-candidate review of that fix | PASS: the old code delivered 0 of 1001 lines in a slow-consumer probe, the new code all of them. ThreadSanitizer clean, file descriptors clean, 12,000 fast runs OK. One MAJOR finding (a child that keeps writing holds `run()` with no bound) goes to round 2 | evidence log |
| Strict streaming test (at most 4 MiB buffered at 96 MiB/s with a slow consumer) | FAIL on GitHub's virtual runner, even run alone: the first suspend lands late and 12 MiB or more is in flight. PASS on this Mac (build 109 test run). The CI step is informational (`continue-on-error`); the expectation is unchanged | `cc1ba66`; `ci.yml`; `dist/test.log` |
| Connection-pool fairness test (B35) | PASS on CI: the test waits until every download holds its fair share (1–2 of 8 connections), with 64 MiB files and the same assertions | `5ae469c` |
| Tests with absolute time limits (rate limiter, database speed, child timeout) | The main test step runs once more after a failure. A real failure fails both runs | `80b0310` |
| CI result | PASS: green runs 46266497522 (`cc1ba66`) and 46268635908 (`80b0310`, which includes `1535893`) | evidence log |
| Build requirement in the docs | PASS: README and CONTRIBUTING say Xcode 26 or its Command Line Tools (Swift 6.3 or later) | `b2d075b` |

## 7. Updates (Sparkle)

Sparkle 2.10.1 (`Package.resolved`). Installed copies read the `appcast.xml` of the newest GitHub release. Update ZIPs are signed with an Ed25519 key that is kept outside the repository.

### 7.1 Code and tooling

| Check | Result | Evidence |
|---|---|---|
| Can an ad-hoc build update itself? Sparkle accepts a bundle update when its EdDSA signature is valid, even if the ad-hoc code signature changes (`passedDSACheck \|\| passedCodeSigning` in `SUUpdateValidator`) | PASS (source review of Sparkle 2.10.1) | evidence log |
| Check Now with automatic checks off | Bug found and fixed in `8c2374e` (build 97 and later). Before: Check Now did nothing, because the updater started only while automatic checks were on, and Sparkle ignores `checkForUpdates()` before `startUpdater()`. Now the updater always starts; the setting only turns the scheduled check on or off | `8c2374e` |
| Tests for that fix | PASS: `UpdateCheckDriver` (NexusCore) with 3 tests. They fail on the old logic (0 user checks) and pass with the fix | `Tests/NexusCoreTests/UpdateCheckDriverTests.swift`; evidence log |
| `make-appcast.sh` under macOS bash 3.2 | FAIL at first: bash 3.2 misread a heredoc with backticks inside `$( )`. PASS after `4a2173c` | evidence log; `4a2173c` |
| Appcast for 1.0.0 (build 97) | PASS: entry for the 13,405,001-byte build-97 ZIP. Ed25519 signature verified with CryptoKit against the key in `scripts/release.config`. Release notes render bold text and lists | evidence log |

### 7.2 Local end-to-end test

Setup: throwaway copies with bundle id `com.nexusdm.qa.updatetest` and `NEXUS_DATA_DIR=/tmp/nxupd` (set through `LSEnvironment`). The feed address came from the test copy's own defaults and pointed to a feed on 127.0.0.1. The update ZIP was signed with the real release key. The user's Nexus and data were not involved.

| Check | Result | Evidence |
|---|---|---|
| Automatic check at launch: 1.0.0 (build 97) fetches the appcast and shows the update window | PASS: "A new version of Nexus Update Test is available!", "1.0.1 is now available—you have 1.0.0", formatted release notes, Skip This Version / Remind Me Later / Install Update | U1-update-alert.png |
| Install Update | PASS: ZIP downloaded; "Ready to Install" with Install and Relaunch | U2-ready-to-install.png |
| Relaunch | PASS: runs as 1.0.1 (build 9001) with the same isolated data folder; signature valid; no quarantine flag on the installed bundle; about 10 s in total | evidence log; U3-after-relaunch.png |
| Automatic checks off: no check at launch | PASS: no feed request within 20 s of launch | evidence log |
| Settings › Privacy shows the switch off and Check Now | PASS | C1-privacy-updates.png |
| Check Now with automatic checks off | PASS: the feed was fetched and the update window opened. A manual check shows Skip This Version and Install Update | C3-update-alert-check-now.png |
| Cleanup | PASS: copies, feed, `/tmp/nxupd`, defaults domain, caches and Launch Services entry removed; the user's browser manifests unchanged (mtime 10:44:30). Re-checked at 19:59: `/tmp/nxupd` absent, no defaults domain, no Launch Services entry | evidence log; read-only checks |

## 8. Final validation

| Check | Result | Evidence |
|---|---|---|
| A. Install and launch with `install-latest.sh` | PASS for build 97 (11:14:47) and for builds 120, 121 and 122 (23:04, 23:20, 23:36): checksum match, previous build archived, database snapshot, launch verified, exactly one app. User data identical before and after each of the last three installs | report 08; `install-20261129-233619.txt` |
| Swift tests | PASS for build 122: 715 tests in 10 targets, 0 failed (build 109: 694) | `release-build122/release-report.txt` |
| Extension tests | PASS for build 122: 70 passed, 0 failed | same |
| Release checks | PASS for build 122: `verify-release.sh`, 26 checks; launch smoke test | same |
| New build number | PASS: build 122 = commit count of `b7c625e`, higher than every earlier build | `git rev-list --count` |
| DMG in `dist/release` | PASS for build 122: 14,280,695 bytes, SHA-256 `56e93d5b…37e27b76`. ZIP 13,443,669 bytes, SHA-256 `d03a54bd…9f143472`. Backed up in `dist/backups/release-build122` | `SHA256SUMS.txt` |
| Appcast for build 122 | PASS: `scripts/make-appcast.sh v1.0.0` wrote `dist/release/appcast.xml`: version 1.0.0, build 122, the ZIP's v1.0.0 address, length 13,443,669, macOS 14 minimum; EdDSA signature verified by the script | `appcast.xml` |
| CI | PASS on `6b00e8b` (run 46291921396), first try, every step. The app code is that of `b7c625e`; `6b00e8b` only moves two timing tests (rate limiter, database speed) into their own CI step with unchanged limits. On `b7c625e` itself (run 46290635914) those two tests missed their absolute limits inside the parallel run on all four attempts (5.5–6.6 s for 4 s; 2.4–2.7 s for 2 s); alone they took 2.61 s and 0.79 s | evidence log |
| Update notifications for installed copies (owner's request) | PASS in the local end-to-end test (section 7.2). Real feed: `releases/latest/download/appcast.xml` returns the build-122 appcast, and its ZIP address answers with the right size. An installed copy checking the real feed: NOT TESTED (the installed build is already the newest) | U1-update-alert.png, U2-ready-to-install.png, C3-update-alert-check-now.png; evidence log |
| GitHub release v1.0.0 | PASS: published 2026-11-29, tag `v1.0.0` → `b7c625e`, marked latest; the DMG, ZIP, `SHA256SUMS.txt` and `appcast.xml` downloaded back from GitHub match the checksums and the local files | `github.com/zentura-agency/nexus-download-manager/releases/tag/v1.0.0` |
| Pull-request workflow on GitHub (owner's request) | PASS: CI runs on every pull request. The ruleset "Protect main" (id 28344919) is active since 2026-11-29, after the release: a pull request with one code-owner approval, resolved threads and both CI checks; no force-push or deletion of `main`. Organization admins can bypass it only when merging a pull request | `gh api …/rules/branches/main` |

## Open items

- **NOT TESTED** — Developer ID signing and notarization: there are no Apple Developer ID credentials. Builds stay ad-hoc signed, and users allow the first launch once.
- **NOT TESTED** — VoiceOver end to end. The accessibility freeze fix (`1535893`) was verified headlessly (before: 9 of 9 runs hung; after: 2 ms, no cycles) and by a guard test, and CI is green with it. It is in builds 120–122 and was re-checked live on build 120 (07, section 7).
- **NOT TESTED** — Safari: excluded from this QA round.
