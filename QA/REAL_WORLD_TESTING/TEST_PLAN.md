# Test plan — real-world browser testing

## Scope
Nexus Download Manager 1.0.0 installed in `/Applications`, tested on this Mac with the user's **real** Chrome, Brave, Firefox and Safari profiles, real Nexus user data, and real mouse and keyboard control of the desktop.

## Safety rules (from the brief)
- Only controlled files from a local test server (`127.0.0.1:8766`): no internet downloads, no malware, and downloaded files are never executed.
- Test downloads go to `~/Downloads/Nexus-QA` only. Existing downloads, profiles, cookies, passwords and sessions are left alone.
- A versioned backup is made before every reinstall (`scripts/qa-install.sh`).
- No security control is weakened (Gatekeeper, SIP, FileVault, TCC). Privacy prompts the tool cannot answer are left to the user.
- Screenshots containing personal data are deleted; reports contain no secrets.

## Test server fixtures
27 files covering archives, installers, documents, images, video and audio, plus:
- `large-96MB.bin` (throttled to 6 MB/s per connection), `noranges-8MB.bin` (no Range support), `flaky-32MB.bin` (drops after 2 MiB for the first 3 requests).
- HLS `master.m3u8` (720p/360p) and DASH `show.mpd`.
- `/status/NNN`, `/reset` and `/hang` error endpoints.
- Reference checksums in `expected.sha256`.

## Areas
1. Integration per browser: install, connected state, permissions, restart persistence.
2. Hand-off paths: automatic capture, context menu, toolbar popup, in-page media button, all links.
3. File types and categories, checked by SHA-256, quarantine attribute, category folder and the absence of a browser duplicate.
4. Media: direct, HLS and DASH; video and audio; hidden audio.
5. Engine: 1/2/4/8/12/16 connections, pause/resume, retry on flaky, no-range fallback, error codes, recovery after an app restart.
6. UI: every screen in light and dark mode.
7. Stability and performance: concurrent downloads, CPU and memory.
8. Database integrity (`PRAGMA integrity_check`) and security checks (socket permissions, quarantine, Keychain).

Status for every item is in TEST_RESULTS.md. Anything not run is marked NOT TESTED or BLOCKED, never PASS.
