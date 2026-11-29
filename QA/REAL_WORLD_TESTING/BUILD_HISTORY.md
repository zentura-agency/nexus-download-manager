# Build history — real-world testing

Every reinstall goes through `scripts/qa-install.sh`: build → back up the installed app to `dist/backups/NexusDownloadManager-1.0.0-build<N>.app` → quit Nexus → install to `/Applications` → verify the code signature → relaunch → append to `dist/build-history.log`. User data in `~/Library/Application Support/NexusDownloadManager` is never touched by the installer.

Signing: ad-hoc, Hardened Runtime. **Not notarized.**

| Build | Commit | Contains | Previous build backed up | Result |
|---|---|---|---|---|
| 26 | 992c07f / 0b33c31 | Baseline installed at the start of real-profile testing | — | B1, B2 found |
| 27 | 3d9d891 | B1 (pop-up over full-screen apps), B2 (popup spacing) | build 26 | B1 verified in full-screen Chrome |
| 28 | 82539a3 | B3 (direct media size), B4 part 1, B5 (MV3 media list persistence) | build 27 | B3, B5 verified |
| 30 | 595ed7b | B4 follow-up, B6 (Local Network description), B7 (Chromium Save As) | build 28 | B7 verified (Brave) |
| 32 | 065e5ac | B8, B9 (YouTube) | build 30 | B9 notice verified |
| 33 | 29df94e | B10, B11, B12 | build 32 | B11, B12 verified (archive.org) |
| 34 | 52a0df6 | B13, B10 panel, B4 fixed widths | build 33 | B14 regression found |
| 35 | 4300978 | B14 | build 34 | DASH, HLS, B7 (Chrome), pause/resume verified |
| 36 | a96477c | B15, B16; **release DMG** (SHA-256 8d0f1d7d…c450), installed from the DMG | build 35 | 458 + 35 tests, 26/26 verify checks; smoke test passed |
| 38–47 | c917d2e … ce80680 | Build 37 work: detection signals, B17–B27, U1–U5 (one install per fix; every previous build backed up) | each previous | see BUILD_37_TEST_RESULTS |
| 49 | ce80680 | **Build 37 release DMG** (SHA-256 f02247e7…ef9eb), installed from the DMG | build 47 | 478 Swift + 43 extension tests, 26/26 verify checks, live smoke test passed |
