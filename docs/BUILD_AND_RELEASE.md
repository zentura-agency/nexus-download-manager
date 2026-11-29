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

## Installing a build on this Mac (one installed copy)

Every build installed on a development or QA Mac goes through one script, so the Mac always has exactly one Nexus app and is never left without a working one:

```bash
scripts/install-latest.sh            # installs dist/release/NexusDownloadManager.dmg
scripts/install-latest.sh --dry-run  # shows every step, changes nothing
scripts/qa-install.sh                # builds from source, then installs through install-latest.sh
```

In order, the script:

1. Recovers from an interrupted earlier run, putting the last known-good build back first.
2. Checks the DMG against `SHA256SUMS.txt`. It also checks the bundle id `com.nexusdm.NexusDownloadManager`, the version and build, the code signature and the arm64 binary. It refuses a quarantined app and never removes the quarantine flag.
3. Archives the installed app as `dist/backups/apps/NexusDownloadManager-<version>-build<N>-<code hash>.app.zip`, with a `.sha256` file. An archive counts only if it extracts to a bundle identical, file by file, to the app.
4. Quits every running Nexus by its process id, wherever it runs from. It stops, with nothing changed, if one won't quit. It then copies the database to `~/Library/Application Support/NexusDownloadManager/Backups/pre-install-<time>/`, keeping only the latest copy.
5. Stages the new app beside the installed one and swaps them with renames.
6. Launches the new app and checks that it runs. Its own process must stay up for at least 5 s, and its IPC socket must come up within 60 s. On any failure, error or interruption, the script puts the previous app back. It restores the database too, if the new build changed it, because an older build refuses a database migrated by a newer one. It then relaunches the previous build, checks that it runs, and exits non-zero.
7. Archives and removes other installed copies in `/Applications` and `~/Applications`, confirmed by bundle id.
8. Converts every `.app` in `dist/backups` into a verified zip, so macOS can't launch old builds or send `nexusdm://` links to them. It unregisters every Launch Services entry with the Nexus bundle id except the installed app.
9. Checks that exactly one installed copy remains, with the expected build. It writes a report to `dist/install-reports/` (`latest.txt` points to the newest).

To go back to an older build, extract its archive with `ditto -x -k <zip> <folder>` and install that app with `scripts/install-latest.sh --app <folder>/<name>.app`. If that build is older than the database's last migration, restore the matching `pre-install-*` database copy first, with Nexus quit.

## Updates (Sparkle) and publishing a release on GitHub

Installed copies check for updates **about once a day** (Settings → Privacy, on by default). Sparkle reads `https://github.com/zentura-agency/nexus-download-manager/releases/latest/download/appcast.xml`. That address always points at the `appcast.xml` of the **newest** GitHub release, so publishing a release is all it takes to notify every installed copy.

**Public values.** `scripts/release.config` holds the public values: the repository, the feed URL and the Ed25519 **public** key. `scripts/build-app.sh` writes them into the app's `Info.plist` (`SUFeedURL`, `SUPublicEDKey`).

**The private update key.** It signs every update and is **not** in the repository. It lives at `~/.nexus-release/sparkle_ed25519_private.key` (folder `0700`, file `0600`), or wherever `NEXUS_SPARKLE_PRIVATE_KEY_FILE` points.

> **Back up the private key now**, for example in your password manager. Without it, no installed copy will accept another update, and users would have to download and install a new release by hand. Anyone who has the key can sign updates, so never commit it, paste it into an issue, or put it in a CI log.

### Publishing a release

1. Update `VERSION`, for example `1.0.1`. Move the *Unreleased* notes in `CHANGELOG.md` under the new version. Commit both.
2. Build the release from a clean, committed tree:
   ```bash
   scripts/build-release.sh          # tests, app, DMG, ZIP, SHA256SUMS.txt, RELEASE_NOTES.md
   ```
3. Edit `dist/release/RELEASE_NOTES.md` if needed (Sparkle shows it in the update window), then sign the ZIP and write the feed:
   ```bash
   scripts/make-appcast.sh v1.0.1    # signs, verifies the signature, writes dist/release/appcast.xml
   ```
4. Install it on your Mac and check it:
   ```bash
   scripts/install-latest.sh
   ```
5. Publish it:
   ```bash
   gh release create v1.0.1 --repo zentura-agency/nexus-download-manager --title "Nexus Download Manager 1.0.1" \
     --notes-file dist/release/RELEASE_NOTES.md \
     dist/release/NexusDownloadManager.dmg dist/release/NexusDownloadManager-ARM64.zip \
     dist/release/SHA256SUMS.txt dist/release/appcast.xml
   ```

**Rules:**
- The tag in step 3 and step 5 must match: the feed points at `releases/download/<tag>/NexusDownloadManager-ARM64.zip`.
- The build number (`CFBundleVersion`, the commit count) must grow with every release. Sparkle compares it to decide what's newer.
- Don't publish a release without `appcast.xml`: `latest/download/appcast.xml` would then point nowhere, and installed copies would show a "couldn't check" message until the next release.
