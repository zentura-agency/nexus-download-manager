# Security report

Date: 2026-11-19. Installed build 35 plus the automated suites. No secrets, cookies or tokens appear in this report.

| Check | Result | Evidence |
|---|---|---|
| Code signature | PASSED (ad-hoc) | `flags=0x10002(adhoc,runtime)`: Hardened Runtime on. **Not Developer ID signed, not notarized.** Gatekeeper (`spctl`) rejects it, as expected for such a build |
| Entitlements | PASSED | Only `automation.apple-events` (scheduled sleep/shutdown) and `cs.disable-library-validation` (ad-hoc builds only, needed for the embedded Sparkle framework). No network-server, file-access or JIT exceptions |
| Architecture | PASSED | `arm64` |
| Native messaging manifest | PASSED | `allowed_origins` is exactly `chrome-extension://nmnhkajmgppenbhgoeaggdecmedfajkg/`; path is the signed `nexus-native-host` inside the app |
| Local socket | PASSED | `IPC/` is `drwx------`, `nexus.sock` is `srw-------` (owner only) |
| Data folder / database | PASSED | Folder `drwx------`, `database.sqlite` `-rw-------`; `PRAGMA integrity_check` = ok |
| Quarantine on downloads | PASSED | Every live download carried `com.apple.quarantine` = `0081;…;Nexus Download Manager;<UUID>` |
| Secrets in logs | PASSED | Scan of `Logs/` for cookie=, password=, authorization:, bearer: no matches |
| URL-scheme requests | PASSED | `nexusdm://add` always shows a confirmation pop-up (verified live: Safari batch and an 8-URL batch) |
| Extension permissions | PASSED | Chrome: downloads, native messaging, site access; cookies only after "Allow"; off in Incognito |
| Redirects | PASSED (automated) | Cross-host redirects strip Cookie and Authorization (tests listed below) |
| Filename sanitization / path traversal | PASSED (automated) | "File names from links are sanitized", "Content-Disposition file name is used and sanitized", "hand-built ../../etc/passwd path is rejected" |
| Non-HTTP schemes | PASSED (automated) | javascript:, file:, data: and similar are rejected for links, HLS segments and manifests |
| YouTube / DRM | PASSED (by design) | Nexus downloads only resources the browser was given; it does not circumvent signatures, DRM or access controls |
| Symlink handling, disk-full, permission-denied | NOT TESTED live | |

macOS security settings were not changed. Safari's "Allow unsigned extensions" was enabled by the user's own authentication, as approved. Chrome's "Ask where to save" was turned on only for the B7 test and then restored to off.
