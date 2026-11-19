# Build and release

## One command

```bash
scripts/build-release.sh
```

This produces `dist/release/`:

| File | Purpose |
|---|---|
| `NexusDownloadManager.dmg` | Drag-to-Applications installer (primary deliverable) |
| `NexusDownloadManager-ARM64.zip` | Zipped app bundle (alternative distribution) |
| `SHA256SUMS.txt` | SHA-256 of the DMG and ZIP |
| `RELEASE_NOTES.md` | Release notes for this version |
| `INSTALLATION.md` | End-user installation guide |
| `release-report.txt` | What ran, what was skipped, signing/notarization status, test summary |

Intermediate files live in `dist/build/`, `dist/stage/` and `.build/`, never in `dist/release/`.

## What the release script does

1. Validates the environment (macOS, arm64, required tools).
2. Builds or reuses the vendor libraries (`scripts/build-vendor.sh`: OpenSSL 3.5.4 and libtorrent-rasterbar 2.0.15, static, arm64, macOS 14 minimum, SHA-256-pinned sources) and resolves Swift packages.
3. Runs `swift test` (all suites) and the browser-extension Node tests. Any failure aborts the release.
4. Builds the Release configuration and assembles the bundle (`scripts/build-app.sh`): main executable, `nexus-native-host`, Safari app extension, browser extensions, icon, Sparkle framework, Info.plist.
5. Verifies the bundle: arm64 slices, bundle identifier, `LSMinimumSystemVersion` 14.0 matching the binary's `minos`, no non-system dylibs, required resources.
6. Launches the built executable in `--smoke-test` mode with an isolated data directory. This checks that bootstrap, SQLite creation, the torrent session and the IPC listener all come up.
7. Stages the app, an `/Applications` symlink, the background artwork and the installation guide, then creates the DMG with `hdiutil` (HFS+, UDZO, zlib-9) and lays out the Finder window via AppleScript.
8. Signs the DMG when a Developer ID identity is configured.
9. Notarizes with `notarytool` when credentials are configured, waits for Apple's verdict, and staples and validates the ticket. Notarization is reported as successful only when Apple returns `Accepted`.
10. Writes the ZIP, the release notes and the checksums.
11. Runs `scripts/verify-release.sh` and writes the report.

Optional steps that aren't configured (DMG signing, notarization) appear as `[SKIPPED]` in the report. Required steps abort with a non-zero exit code.

## Signing and notarization

No credentials are stored in the repository. Provide them through the environment:

```bash
# 1. Developer ID Application certificate in your login keychain:
security find-identity -v -p codesigning
export NEXUS_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"

# 2. Notarization credentials (pick one):
xcrun notarytool store-credentials nexus-notary --apple-id you@example.com --team-id TEAMID
export NEXUS_NOTARY_PROFILE=nexus-notary
#   or: export NEXUS_APPLE_ID=… NEXUS_TEAM_ID=… NEXUS_APP_PASSWORD=<app-specific password>

scripts/build-release.sh
```

What gets signed (inside-out): Sparkle's helpers and framework, the Safari app extension (with `com.apple.security.app-sandbox`), `nexus-native-host`, then the app with the Hardened Runtime (`--options runtime`) and `Resources/NexusDownloadManager.entitlements`, which only adds `com.apple.security.automation.apple-events` for user-scheduled sleep/shutdown. With a Developer ID identity, `--timestamp` is added and the DMG is signed too.

Without an identity the app is **ad-hoc signed** (`codesign -s -`) with the Hardened Runtime enabled. It runs on the build Mac and on other Macs after the one-time “Open” approval described in `INSTALLATION.md`.

To complete signing and notarization of an existing ad-hoc build manually:

```bash
APP=dist/build/NexusDownloadManager.app
ID="Developer ID Application: Your Name (TEAMID)"
codesign --force --options runtime --timestamp --sign "$ID" "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/"*.xpc
codesign --force --options runtime --timestamp --sign "$ID" "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate" "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app" "$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --options runtime --timestamp --sign "$ID" --entitlements BrowserExtensions/safari/Handler/Extension.entitlements "$APP/Contents/PlugIns/NexusSafariExtension.appex"
codesign --force --options runtime --timestamp --sign "$ID" --entitlements Resources/NativeHost.entitlements "$APP/Contents/MacOS/nexus-native-host"
codesign --force --options runtime --timestamp --sign "$ID" --entitlements Resources/NexusDownloadManager.entitlements "$APP"
# rebuild the DMG (scripts/build-release.sh does this), then:
codesign --force --timestamp --sign "$ID" dist/release/NexusDownloadManager.dmg
xcrun notarytool submit dist/release/NexusDownloadManager.dmg --keychain-profile nexus-notary --wait
xcrun stapler staple dist/release/NexusDownloadManager.dmg
spctl -a -t open --context context:primary-signature -vv dist/release/NexusDownloadManager.dmg
```

## Versioning

- Marketing version: the `VERSION` file (semantic versioning), written to `CFBundleShortVersionString`.
- Build number: `git rev-list --count HEAD` (override with `NEXUS_BUILD_NUMBER`), written to `CFBundleVersion`.
- Record user-visible changes in `CHANGELOG.md`.

## Optional automatic updates (Sparkle)

Updates are disabled unless you build with:

```bash
export NEXUS_SPARKLE_FEED_URL=https://example.com/nexus/appcast.xml
export NEXUS_SPARKLE_PUBLIC_KEY=<EdDSA public key from Sparkle's generate_keys>
```

Even then, the user must turn on *Check for updates* in **Settings → Privacy**. With no feed configured, the `SUFeedURL`/`SUPublicEDKey` keys are removed from Info.plist and no update traffic is ever made.

## Architecture targets

- **arm64** is the only shipped architecture, compiled natively for Apple silicon with a macOS 14.0 deployment target across the app, OpenSSL and libtorrent.
- **Universal binaries** aren't produced. SwiftPM can only build multi-architecture products through Xcode's build system, which isn't available with Command Line Tools. Building x86_64 separately would also need x86_64 vendor libraries (`NEXUS_ARCH=x86_64 scripts/build-vendor.sh`) and a `lipo` merge, which is documented here but not automated.

## Verifying a release

```bash
scripts/verify-release.sh            # checks dist/release
scripts/verify-release.sh /path/dir  # checks another directory
```

It mounts the DMG read-only, then checks the bundle's architecture, identifier, version, minimum OS, resources, absence of development artefacts and key material, the code signature and Hardened Runtime, DMG signature and notarization status (reported, not assumed), the Gatekeeper assessment, and the checksums.
