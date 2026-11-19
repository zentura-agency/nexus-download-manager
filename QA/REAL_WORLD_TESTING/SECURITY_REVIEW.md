# Security review (Build 37)

Scope: the changes made in Build 37, plus a re-check of the Build 36 checks (SECURITY_REPORT.md).

| Change / area | Risk considered | Result |
|---|---|---|
| Page title sent with downloads (B17) | Injection into file names | Control characters stripped; length checked by the validator (`maxPageTitleBytes`); `FilenameSanitizer` builds the final name; `/` and `\` in titles become `_`. Tested |
| `Content-Disposition` names in the extension | Path traversal (`../../evil.mp4`) | Only the base name is kept (test). The app sanitizes again |
| Content scripts in all frames | Leaking data from embedded third-party frames | Frames only report media URLs to the extension. Only the top frame answers "links on this page" and supplies the title |
| HLS playlist read for classification (B20) | Unwanted requests, credential use | Only for a URL the page itself loaded; one attempt, 4 s, 256 KB; `force-cache` with the page's own credentials (the browser's normal behaviour); never follows segments; nothing sent to Nexus |
| Separate metadata connection pool (B25) | TLS or proxy handling differs | Same session configuration and same delegate class (TLS validation, redirect policy, proxy credentials); only the per-host limit is 4 |
| Keep-awake (B26) | Battery, system settings | `ProcessInfo.beginActivity(.idleSystemSleepDisabled)` only while downloads run; released on completion and shutdown; user setting; the display still sleeps; no system setting changed |
| Retry changes (B22, B23) | Retry storms | Bounded by the retry policy with backoff; B22 test proves a download that always fails ends |
| Folder picker sheet (U3) | — | Standard `NSOpenPanel`; no new file access |
| Test-binary re-signing (T1) | Signing weakened | Ad-hoc re-sign of **debug test executables only**, during `swift test`; shipped binaries are signed by build-app.sh as before |
| YouTube / DRM | Circumvention | Unchanged: no signature reverse-engineering, no decryption, no private APIs |

No secrets, cookies or tokens appear in logs or in these reports. Signed URLs in screenshots are redacted by the app (`URLValidator.redacted`).
