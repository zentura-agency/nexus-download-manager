# 08 — Single-build installation and cleanup

**Result: every install on 2026-11-29 passed (builds 91, 97, 120, 121 and 122). Exactly one Nexus app is installed: build 122, the final build. The installer's test suite passed 71 of 71.**

| | |
|---|---|
| Date | 2026-11-29 |
| Builds covered | installs of build 91 (09:16:17), build 97 (11:14:47), build 120 (23:04:46), build 121 (23:20:25) and build 122 (23:36:19). The build-86 install of 2026-11-26 is listed for history |
| Environment | MacBook with Apple silicon, macOS 27.2.1 |
| QA profile | `NEXUS_DATA_DIR=/tmp/nxqa`. The user's own data untouched by the QA tests. The installer itself works on the real installation: it replaces the app and snapshots the user's database |
| Signing | ad-hoc. No Developer ID signing, no notarization. The installer checks the ad-hoc signature with `codesign --verify --deep --strict` |
| Installer | `scripts/install-latest.sh`, last changed in `9ca5e63` (2026-11-26). Tests in `scripts/tests/install-latest/` |
| Times | local time (UTC+6), as in the install reports |
| Sources | QA evidence log; `dist/install-reports/`; the installer and its tests; read-only checks at 19:59 local; the screenshots named below |

## 0. Final installs: builds 120, 121 and 122

| Check | Build 120 (23:04:46) | Build 121 (23:20:25) | Build 122 (23:36:19, final) |
|---|---|---|---|
| DMG checksum matches `SHA256SUMS.txt` | PASS | PASS (`0f6fedcf…`) | PASS (`56e93d5b…`) |
| New app checked: 1.0.0, bundle id, signature, arm64 | PASS | PASS | PASS |
| Previous build archived and verified | PASS: build 97 | PASS: build 120 (`…build120-1a1bc35c1da6.app.zip`) | PASS: build 121 (`…build121-f48e5a987e37.app.zip`) |
| Running Nexus quit first | PASS: none running | PASS: the QA instance had been quit by the tester | PASS: the installer quit the QA instance (pid 53152) |
| Database snapshot | PASS: `pre-install-20261129-230446` | PASS: `pre-install-20261129-232025` | PASS: `pre-install-20261129-233619` |
| Launch verified (own process up, IPC listening) | PASS | PASS: pid 52862 | PASS: pid 60553 |
| Launch Services | PASS | PASS: 1 other registration removed | PASS: 1 other registration removed; only `/Applications/NexusDownloadManager.app` is registered now |
| Exactly one Nexus app | PASS | PASS | PASS: "RESULT: exactly one Nexus app installed … build 122" |
| User data preserved (record counts before and after, read-only) | PASS | PASS | PASS: downloads 0, history 0, queue 1, categories 6, torrents 2, browser integrations 3 — the same before and after |
| User's Nexus left as found (it was not running) | PASS: quit after the launch check | PASS | PASS |

Install reports: `dist/install-reports/install-20261129-230446.txt`, `install-20261129-232025.txt`, `install-20261129-233619.txt`. The record counts differ from the morning's because of the user's own activity during the day (one torrent added, the list cleared), not because of the installs.

## 1. Criterion A: install of build 97 (11:14:47)

| Check | Result | Evidence |
|---|---|---|
| Installed with `scripts/install-latest.sh` from `dist/release/NexusDownloadManager.dmg` | PASS | `dist/install-reports/install-20261129-111447.txt` |
| DMG checksum | PASS: `1dfa7b6b…6aeb63` matches `SHA256SUMS.txt` | same |
| New app checked before the install | PASS: 1.0.0, build 97; bundle id, signature and arm64 verified | same |
| Previous build archived | PASS: build 91 → `dist/backups/apps/NexusDownloadManager-1.0.0-build91-1883c71e6d6a.app.zip`, matched file by file. Its `.sha256` verifies (re-checked at 19:59) | same; `shasum -c` |
| Database snapshot | PASS: `~/Library/Application Support/NexusDownloadManager/Backups/pre-install-20261129-111447` | same; folder present at 19:59 |
| Launch verified | PASS: pid 77451, running from `/Applications`, IPC listening, up 5 s | same |
| Old working copy removed only after the launch check | PASS: `.NexusDownloadManager.app.previous` removed | same |
| Other installed copies | PASS: none found (removed: 0) | same |
| Launch Services | PASS: 1 other Nexus registration removed; the installed app registered | same |
| Exactly one Nexus app | PASS: "RESULT: exactly one Nexus app installed … version 1.0.0, build 97" | same |
| User's Nexus left as found | PASS: it was not running before the install, so it was quit after the launch check | evidence log |
| User data preserved | Not counted for this install. Counted before and after the final installs: PASS (section 0) | evidence log; `install-latest.sh` |

## 2. Install of build 91 (09:16:17)

| Check | Result | Evidence |
|---|---|---|
| DMG checksum | PASS: `a6f0f6ba…ec91c7` matches `SHA256SUMS.txt` | `dist/install-reports/install-20261129-091617.txt` |
| New app checked before the install | PASS: 1.0.0, build 91; bundle id, signature and arm64 verified | same |
| Previous build archived | PASS: build 86 → `dist/backups/apps/NexusDownloadManager-1.0.0-build86-fb7955e39a46.app.zip`. Its `.sha256` verifies (re-checked at 19:59) | same; `shasum -c` |
| Running Nexus quit first | PASS: the user's Nexus (pid 43109) was asked to quit and did | same |
| Database snapshot | PASS: `pre-install-20261129-091617`. The 11:14:47 install replaced it; the installer keeps only the newest snapshot | same; `install-latest.sh` |
| Launch verified | PASS: pid 54412, running from `/Applications`, IPC listening, up 5 s | same |
| Other copies and Launch Services | PASS: no other copies; 3 other Nexus registrations removed | same |
| Exactly one Nexus app | PASS: build 91 | same |
| User data after the install | PASS: the Dashboard showed the existing records (3 downloads, all completed; 1 torrent, paused), and About showed "Version 1.0.0 (91)". No count was taken before the install | A1-after-install.png (09:16), A3-front.png (09:17) |

## 3. Install history

| Time (local) | Change | DMG SHA-256 | Archived | Launch check | Other copies | Launch Services entries removed | Result |
|---|---|---|---|---|---|---|---|
| 2026-11-26 08:30:11 | build 81 → 86 | `2f829833…` | build 81; also 39 old `.app` backups turned into verified zips | pid 8735, IPC, 5 s | 0 | 3 | exactly one (86) |
| 2026-11-29 09:16:17 | build 86 → 91 | `a6f0f6ba…` | build 86 | pid 54412, IPC, 5 s | 0 | 3 | exactly one (91) |
| 2026-11-29 11:14:47 | build 91 → 97 | `1dfa7b6b…` | build 91 | pid 77451, IPC, 5 s | 0 | 1 | exactly one (97) |

`dist/install-reports/latest.txt` points to the 11:14:47 report.

## 4. What the installer does

From `scripts/install-latest.sh` and `docs/BUILD_AND_RELEASE.md`. The working app is never removed before the new one has proved itself.

1. **Recovery.** If an earlier run was killed, the last known-good app (`.previous`) goes back in place first.
2. **Artifact check.** The DMG's SHA-256 must match `SHA256SUMS.txt`. The app must have the bundle id `com.nexusdm.NexusDownloadManager`, a version and build, a valid signature and an arm64 binary. A quarantined app is refused; the script never removes the quarantine flag.
3. **Archive.** The installed app becomes `dist/backups/apps/NexusDownloadManager-<version>-build<N>-<code hash>.app.zip` with a `.sha256` file. An archive counts only if it extracts to a bundle identical, file by file, to the app.
4. **Quit and snapshot.** Every running Nexus is asked to quit by its process id, wherever it runs from. If one does not quit within 60 s, the script stops with nothing changed. Then `database.sqlite` (with its `-wal` and `-shm` files) is copied to `Backups/pre-install-<time>` (folder mode 700). Only the newest snapshot is kept.
5. **Swap.** The new app is copied next to the installed one, checked again, and swapped in with renames.
6. **Launch check.** The new process must run from the installed path, stay up at least 5 s, and bring up its IPC socket within 60 s.
7. **Rollback.** On any failure, error or interruption (Ctrl-C, closed terminal), the previous app goes back, from `.previous` or from its archive. The database is restored only if the new build changed it. The previous build is relaunched and checked, and the script exits non-zero.
8. **Other copies.** Other installed copies in `/Applications` and `~/Applications` are confirmed by bundle id, quit by process id, archived, then removed.
9. **Backups and Launch Services.** `.app` backups in `dist/backups` become verified zips. Every Launch Services entry with the Nexus bundle id is unregistered, except the installed app.
10. **Final check.** Exactly one installed copy must remain, with the expected build. A report goes to `dist/install-reports/`.

Safety rails: the script removes only confirmed Nexus bundles and refuses protected folders (`/`, `/Applications`, the home folder, the repository, `dist`, the backups folder). `--dry-run` changes nothing. Test options keep tests away from `/Applications`.

## 5. Installer regression suite

`scripts/tests/install-latest/run.sh` uses fake Nexus bundles (a small Swift app, ad-hoc signed) in a throwaway sandbox. It never touches `/Applications`, the real Nexus data or real Nexus processes. It unregisters its fakes from Launch Services at the end. It takes about 3 minutes.

| Case | Scenario | Checks |
|---|---|---|
| T1 | Fresh install; launch verified | 4 |
| T2 | Upgrade while the old build runs: old build quit by pid, archived with `.sha256`, database snapshot, no `.previous` left, exactly one | 8 |
| T3 | New build crashes: rollback, database restored, previous build relaunched and verified, no hidden leftovers | 5 |
| T4 | New build never opens its IPC socket: rollback after 60 s | 4 |
| T5 | Interrupt right after the swap: the exit trap restores the previous build (exit code 130) | 4 |
| T6 | Leftovers of a killed run: last known-good build put back, then the new build installed | 5 |
| T7 | A running duplicate "Nexus (1).app" in a second folder: quit by pid, archived, removed; the installed app keeps running | 7 |
| T8 | Two backups with the same build number but different content: two archives; a re-run reuses a matching archive; a non-Nexus `.app` is skipped | 5 |
| T9 | `--target` alone never reaches the real `/Applications` | 2 |
| T10 | Identical build that is not running: the launch check still runs | 2 |
| T11 | Quarantined app refused; nothing changed | 3 |
| T12 | DMG install with checksum; tampered checksum refused; DMG detached | 7 |
| T13 | Dry run changes nothing | 3 |
| T14 | A damaged installed app (broken signature) can still be replaced | 4 |
| T15 | A non-Nexus app at the target is refused and left intact | 3 |
| T16 | A backup with another folder name but the same content reuses the archive | 3 |
| T17 | Same name, different content: its own archive | 2 |
| | **Total** | **71** |

| Check | Result | Evidence |
|---|---|---|
| Suite present: 17 cases, 71 checks | Present (counted in `run.sh`) | `scripts/tests/install-latest/run.sh`; commit `9ca5e63` |
| Suite run | PASS: re-run at 23:45 on 2026-11-29: "RESULT: 71 passed, 0 failed" | `run.sh` output |
| Installer unchanged since the suite was added | PASS: the last change to `install-latest.sh` is `9ca5e63`, the commit that added the suite. No local changes | `git log`; `git status` |
| shellcheck of `install-latest.sh` | PASS: CI job "Browser extensions and scripts", part of the green runs 46266497522 and 46268635908 | `ci.yml`; evidence log |
| Rollback with a real build | NOT TESTED: all three real installs succeeded. Only the suite exercises rollback (T3 to T6) | install reports |

## 6. State at report time

Read-only checks, 2026-11-29 19:59 local.

| Check | Result | Evidence |
|---|---|---|
| Installed build | 1.0.0, build 97, at `/Applications/NexusDownloadManager.app` (at 19:59; now build 122, section 0) | `Info.plist` |
| Nexus apps in `/Applications` and `~/Applications` | exactly one | scan by bundle id |
| Hidden installer copies (`.installing`, `.previous`, `.failed`) | none | `/Applications` listing |
| Database snapshots | one: `pre-install-20261129-111447` | `Backups` folder listing |
| App archives | 42 zips in `dist/backups/apps`. The build-86 and build-91 archives verify against their `.sha256` | `shasum -c` |
| Launch Services entries for `com.nexusdm.NexusDownloadManager` | 2: the installed app, and a stale entry for `/Volumes/Nexus Download Manager/NexusDownloadManager.app`. No such volume is mounted. The origin of the entry is not recorded | `lsregister -dump`; `mount` |
| Running Nexus processes | one: the QA instance (pid 82458, from `/Applications`, started 11:37:02, `NEXUS_DATA_DIR=/tmp/nxqa`, database `/tmp/nxqa/database.sqlite`). The user's own Nexus is not running | `ps`; `lsof` |
| Build outputs | `dist/build` and `dist/stage` hold build 109. Neither is registered with Launch Services | `Info.plist`; `lsregister -dump` |

## 7. QA artifacts and cleanup

| Check | Result | Evidence |
|---|---|---|
| Updater test leftovers | PASS: removed (copies, local feed, `/tmp/nxupd`, defaults domain, caches, Launch Services entry). Re-checked at 19:59: `/tmp/nxupd` absent, no `com.nexusdm.qa.updatetest` defaults domain, no Launch Services entry | evidence log; read-only checks |
| User's browsers | PASS: the user's Chrome, Brave and Firefox were not used. Their native-messaging manifests were unchanged (mtime 10:44:30) | evidence log |
| QA Chrome | PASS: closed | evidence log |
| QA profiles and downloads: `/tmp/nxqa` (334 MB), `/tmp/nxqa-dl` (93 MB), `/tmp/nxqa-first` (330 MB) | PASS: deleted (each exact path checked first; no process used them) | `du`; `ls` |
| Throwaway browser profiles: `/tmp/nxqa-chrome` (239 MB), `/tmp/nxqa-brave` (193 MB), `/tmp/nxqa-firefox` (183 MB) | PASS: those browsers quit (only processes started with these profiles), then the folders deleted. The user's own Chrome kept running, untouched | `ps`; `ls` |
| QA Nexus instances | PASS: all quit; no Nexus is running | `pgrep` |
| Local test servers on ports 8766, 8767 and 8768 | PASS: stopped (each confirmed as a scratchpad server first); the ports are closed | `lsof`; `ps` |
| Stale Launch Services entry for the DMG volume | PASS: gone; the only registration is `/Applications/NexusDownloadManager.app` | `lsregister -dump` |
| Workflow worktrees under `.claude/worktrees` (19) and their branches | PASS: removed after a check: every commit was in `main` as the same or a later patch, except the design direction that was not chosen. Their uncommitted diffs (3) and untracked files (8), and the branch tips, were saved to the session scratchpad first (`worktree-archive/`) | `git worktree list`; `git branch` |
| Nexus's native-messaging manifests for Chrome, Brave and Firefox | Content unchanged: they point to the installed helper with the same extension IDs. Nexus rewrites them at every launch, so their date is 23:43 (a QA launch) | `stat`; file contents |

Kept on purpose, not QA artifacts: the release backups (`dist/backups/release-build36` to `release-build109`, 14 folders, and `release-previous`), the app archives in `dist/backups/apps`, and the newest database snapshot. They are the rollback copies.

Screenshots stay in the session scratchpad, outside the repository. A1-after-install.png and A3-front.png show the user's own download names, so keep them out of the repository.

## Open items

- **NOT TESTED** — Rollback with a real build. No real install failed, so only the sandbox suite exercises it.
- **NOT TESTED** — The end-user path (open the DMG, drag the app to Applications, Open Anyway). On this Mac, every install goes through `install-latest.sh` by policy.
