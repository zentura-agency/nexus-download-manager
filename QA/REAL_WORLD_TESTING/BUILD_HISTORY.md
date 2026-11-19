# Build history — real-world testing

Every reinstall goes through `scripts/qa-install.sh`: build → back up the installed app to `dist/backups/NexusDownloadManager-1.0.0-build<N>.app` → quit Nexus → install to `/Applications` → verify the code signature → relaunch → append to `dist/build-history.log`. User data in `~/Library/Application Support/NexusDownloadManager` is never touched by the installer.

Signing: ad-hoc, Hardened Runtime. **Not notarized.**

| Build | Commit | Contains | Previous build backed up | Result |
|---|---|---|---|---|
| 26 | edb3ea7 / 2024d16 | Baseline installed at the start of real-profile testing | — | B1, B2 found |
| 27 | b512a8b | B1 (pop-up over full-screen apps), B2 (popup spacing) | build 26 | B1 verified in full-screen Chrome |
| 28 | 2b15a92 | B3 (direct media size), B4 part 1, B5 (MV3 media list persistence) | build 27 | B3, B5 verified |
| 30 | b278f75 | B4 follow-up, B6 (Local Network description), B7 (Chromium Save As) | build 28 | see TEST_RESULTS |
