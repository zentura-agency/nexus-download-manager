# Final Safari extension report

## Root cause (confirmed live and in code)
- The Nexus Safari extension and the app are **ad-hoc signed**: `Signature=adhoc`, `TeamIdentifier=not set`, `flags=0x10002(adhoc,runtime)` (build-app.sh:18 defaults to identity "-").
- Apple's documentation (developer.apple.com/documentation/safariservices/running-your-safari-web-extension) says Safari ignores unsigned extensions unless **Develop → "Allow unsigned extensions"** is on, and that **"the 'Allow unsigned extensions' setting resets when you quit Safari"**.
- **Live, 2026-11-20 03:22:** after the earlier sessions' quits, Safari → Settings → Extensions lists **no** Nexus extension, and Developer → "Allow unsigned extensions" is **off**. pluginkit still lists `com.nexusdm.NexusDownloadManager.SafariExtension (1.0.0)`, so macOS has it registered and Safari is the one hiding it.
- Ruled out by audit: bundle IDs (the appex ID is prefixed by the app ID), extension point `com.apple.Safari.web-extension`, sandbox entitlement, packaging, manifest. None of these is the cause.

## Status
| Test | Status |
|---|---|
| Extension installed and registered with macOS | PASS |
| Stays enabled after Safari quits | **BLOCKED**: needs Apple Development or Developer ID signing (a Team ID); no certificate is configured (`security find-identity`: 0 valid identities) |
| Media detection, hand-off to Nexus, file naming, quarantine | PASS in Build 36 while enabled; not repeated (it would need the user to turn the developer setting on again with their password) |
| HLS/DASH in Safari | limitation: there is no webRequest API in Safari; streams are only found by URL extension |

## What would fix it
Set `NEXUS_SIGN_IDENTITY` to an "Apple Development" (local) or "Developer ID Application" (distribution) identity, then rebuild. For distribution, also notarize (`NEXUS_NOTARY_PROFILE`). No source change is needed. Nexus does not work around Safari's security setting.
