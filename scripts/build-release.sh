#!/usr/bin/env bash
# Nexus Download Manager — repeatable release build.
#
#   scripts/build-release.sh            full release (tests + build + DMG + checks)
#   NEXUS_SKIP_TESTS=1 scripts/build-release.sh   skip the test suite (NOT for public releases)
#
# Signing / notarization (all optional; never hardcoded):
#   NEXUS_SIGN_IDENTITY     "Developer ID Application: Name (TEAMID)"; default "-" (ad-hoc)
#   NEXUS_NOTARY_PROFILE    keychain profile created with `xcrun notarytool store-credentials`
#     or NEXUS_APPLE_ID + NEXUS_TEAM_ID + NEXUS_APP_PASSWORD (app-specific password)
#
# Artifacts: dist/release/{NexusDownloadManager.dmg, NexusDownloadManager-ARM64.zip,
#            SHA256SUMS.txt, RELEASE_NOTES.md, INSTALLATION.md, release-report.txt}
# Exits non-zero when any required step fails. Optional steps that are not configured are
# reported explicitly as SKIPPED in the release report — never silently.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="$(tr -d '[:space:]' < VERSION)"
RELEASE="$ROOT/dist/release"
STAGE="$ROOT/dist/stage"
APP_NAME="NexusDownloadManager.app"
DMG="$RELEASE/NexusDownloadManager.dmg"
ZIP="$RELEASE/NexusDownloadManager-ARM64.zip"
REPORT="$RELEASE/release-report.txt"
VOLNAME="Nexus Download Manager"
SIGN_IDENTITY="${NEXUS_SIGN_IDENTITY:--}"
BUNDLE_ID="com.nexusdm.NexusDownloadManager"
START_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

declare -a REPORT_LINES=()
step_ok()   { REPORT_LINES+=("[OK]      $1"); printf '\033[1;32m[release] ✔\033[0m %s\n' "$1" >&2; }
step_skip() { REPORT_LINES+=("[SKIPPED] $1"); printf '\033[1;33m[release] ⚠\033[0m %s\n' "$1" >&2; }
step_warn() { REPORT_LINES+=("[WARNING] $1"); printf '\033[1;33m[release] ⚠\033[0m %s\n' "$1" >&2; }
die()       { printf '\033[1;31m[release] ✘ %s\033[0m\n' "$1" >&2; REPORT_LINES+=("[FAILED]  $1"); write_report; exit 1; }

write_report() {
  mkdir -p "$RELEASE"
  {
    echo "Nexus Download Manager — release report"
    echo "======================================="
    echo "Version:            $VERSION (build ${NEXUS_BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo ?)})"
    echo "Git commit:         $(git rev-parse --short HEAD 2>/dev/null || echo unknown)$(git diff --quiet 2>/dev/null || echo ' (dirty)')"
    echo "Started:            $START_TS"
    echo "Finished:           $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "Host:               $(sw_vers -productName) $(sw_vers -productVersion) ($(uname -m))"
    echo "Swift:              $(swift --version 2>/dev/null | head -1)"
    echo "Signing identity:   $SIGN_IDENTITY"
    echo
    echo "Steps"
    echo "-----"
    printf '%s\n' "${REPORT_LINES[@]}"
    if [ -f "$DMG" ]; then
      echo
      echo "Artifacts"
      echo "---------"
      (cd "$RELEASE" && ls -l | tail -n +2)
    fi
    if [ -n "${TEST_SUMMARY:-}" ]; then
      echo
      echo "Test summary"
      echo "------------"
      echo "$TEST_SUMMARY"
    fi
  } > "$REPORT"
}

# ---------- 1. Environment ----------
[ "$(uname -s)" = "Darwin" ] || die "must run on macOS"
[ "$(uname -m)" = "arm64" ] || step_warn "host is $(uname -m); building arm64 via cross-compilation"
for tool in swift swiftc hdiutil codesign iconutil ditto shasum plutil lipo; do
  command -v "$tool" >/dev/null || die "required tool missing: $tool"
done
[ -n "$VERSION" ] || die "VERSION file empty"
step_ok "environment validated (macOS $(sw_vers -productVersion), $(swift --version 2>/dev/null | head -1 | sed 's/.*Swift version \([0-9.]*\).*/Swift \1/'))"

# ---------- 2. Dependencies ----------
"$ROOT/scripts/build-vendor.sh" || die "vendor build (OpenSSL + libtorrent) failed"
swift package resolve >/dev/null 2>&1 || die "swift package resolve failed"
step_ok "dependencies resolved (GRDB, Sparkle, libtorrent-rasterbar, OpenSSL)"

# ---------- 3. Tests ----------
if [ "${NEXUS_SKIP_TESTS:-0}" = "1" ]; then
  step_skip "test suite (NEXUS_SKIP_TESTS=1)"
else
  TEST_LOG="$ROOT/dist/test.log"
  mkdir -p "$ROOT/dist"
  # shellcheck source=lib/swift-retry.sh
  source "$ROOT/scripts/lib/swift-retry.sh"
  if swift_retry swift build --build-tests > "$ROOT/dist/test-build.log" 2>&1 \
     && ensure_test_executables_signed \
     && swift test --skip-build 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > "$TEST_LOG"; then
    TOTAL_TESTS="$(grep -E '^✔ Test run with' "$TEST_LOG" | sed -E 's/.*with ([0-9]+) tests.*/\1/' | paste -sd+ - | bc)"
    TEST_SUMMARY="$TOTAL_TESTS tests in $(grep -cE '^✔ Test run with' "$TEST_LOG") test targets passed, 0 failed
$(grep -E 'Test run with' "$TEST_LOG")"
    step_ok "swift test: $(head -1 <<<"$TEST_SUMMARY")"
  else
    TEST_SUMMARY="$(grep -E 'Test run with|✘' "$TEST_LOG" | tail -20)"
    die "swift test failed (see dist/test.log)"
  fi
  if command -v node >/dev/null; then
    if node --test "$ROOT/BrowserExtensions/tests/" > "$ROOT/dist/node-test.log" 2>&1; then
      step_ok "browser extension tests (node --test): $(grep -E '^ℹ (pass|fail) ' "$ROOT/dist/node-test.log" | tr -d 'ℹ' | paste -sd, -)"
    else
      die "browser extension tests failed (see dist/node-test.log)"
    fi
  else
    step_skip "browser extension tests (node not installed)"
  fi
fi

# ---------- 4. Build ----------
APP_BUILT="$("$ROOT/scripts/build-app.sh" | tail -1)" || die "application build failed"
[ -d "$APP_BUILT" ] || die "application bundle not produced"
step_ok "Release build assembled ($APP_BUILT)"

# ---------- 5. Bundle verification ----------
EXE="$APP_BUILT/Contents/MacOS/NexusDownloadManager"
[ -x "$EXE" ] || die "main executable missing"
ARCHS="$(lipo -archs "$EXE")"
echo "$ARCHS" | grep -qw arm64 || die "executable is not arm64 (found: $ARCHS)"
for f in "$APP_BUILT/Contents/MacOS/nexus-native-host" "$APP_BUILT/Contents/PlugIns/NexusSafariExtension.appex/Contents/MacOS/NexusSafariExtension"; do
  lipo -archs "$f" | grep -qw arm64 || die "$(basename "$f") is not arm64"
done
BID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUILT/Contents/Info.plist")"
[ "$BID" = "$BUNDLE_ID" ] || die "unexpected bundle id $BID"
MINOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP_BUILT/Contents/Info.plist")"
BUILT_MINOS="$(otool -l "$EXE" | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}')"
[ "$MINOS" = "14.0" ] || die "LSMinimumSystemVersion is $MINOS, expected 14.0"
[ "${BUILT_MINOS%%.*}" = "14" ] || die "binary minos is $BUILT_MINOS, expected 14.x"
# Self-contained: no dylibs outside the system and the bundle.
if otool -L "$EXE" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/|@rpath/Sparkle.framework)' | grep -q .; then
  otool -L "$EXE" >&2
  die "executable links non-system libraries"
fi
for res in AppIcon.icns BrowserExtensions/chrome/manifest.json BrowserExtensions/firefox/manifest.json BrowserExtensions/safari/manifest.json; do
  [ -e "$APP_BUILT/Contents/Resources/$res" ] || die "missing resource $res"
done
step_ok "bundle verified (arch: $ARCHS, id: $BID, minimum macOS $MINOS, binary minos $BUILT_MINOS, no external dylibs)"

# Launch smoke test with an isolated data directory.
SMOKE_DIR="$(mktemp -d /tmp/nexus-smoke.XXXXXX)"
NEXUS_DATA_DIR="$SMOKE_DIR" NEXUS_SMOKE_TEST=1 "$EXE" --smoke-test > "$SMOKE_DIR/smoke.log" 2>&1 &
SMOKE_PID=$!
SMOKE_OK=0
for _ in $(seq 1 60); do
  if ! kill -0 "$SMOKE_PID" 2>/dev/null; then break; fi
  sleep 0.5
done
if kill -0 "$SMOKE_PID" 2>/dev/null; then kill "$SMOKE_PID" 2>/dev/null || true; fi
wait "$SMOKE_PID" 2>/dev/null && SMOKE_OK=1 || SMOKE_OK=0
if [ "$SMOKE_OK" = "1" ] && grep -q "SMOKE-TEST-PASSED" "$SMOKE_DIR/smoke.log" && [ -f "$SMOKE_DIR/database.sqlite" ]; then
  step_ok "launch smoke test (bootstrap, SQLite created, torrent session started, IPC listening)"
else
  cat "$SMOKE_DIR/smoke.log" >&2 || true
  die "launch smoke test failed"
fi
rm -rf "$SMOKE_DIR"

# ---------- 6. Staging ----------
rm -rf "$STAGE" "$RELEASE"
mkdir -p "$STAGE" "$RELEASE"
ditto "$APP_BUILT" "$STAGE/$APP_NAME"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$STAGE/.background"
cp "$ROOT/.build/assets/dmg-background.png" "$STAGE/.background/background.png"
cp "$ROOT/.build/assets/dmg-background@2x.png" "$STAGE/.background/background@2x.png"
tiffutil -cathidpicheck "$STAGE/.background/background.png" "$STAGE/.background/background@2x.png" \
  -out "$STAGE/.background/background.tiff" >/dev/null 2>&1 || cp "$STAGE/.background/background.png" "$STAGE/.background/background.tiff"
cp "$ROOT/docs/INSTALLATION.md" "$STAGE/Installation Instructions.md"
cp "$ROOT/.build/assets/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
step_ok "staging directory prepared"

# ---------- 7. DMG ----------
RW_DMG="$ROOT/dist/nexus-rw.dmg"
rm -f "$RW_DMG"
SIZE_MB=$(( $(du -sm "$STAGE" | awk '{print $1}') + 40 ))
hdiutil create -quiet -srcfolder "$STAGE" -volname "$VOLNAME" -fs HFS+ -fsargs "-c c=64,a=16,e=16" \
  -format UDRW -size "${SIZE_MB}m" "$RW_DMG" || die "hdiutil create failed"
MOUNT_DIR="/Volumes/$VOLNAME"
[ -d "$MOUNT_DIR" ] && hdiutil detach -quiet "$MOUNT_DIR" -force || true
hdiutil attach -quiet -readwrite -noverify -noautoopen -mountpoint "$MOUNT_DIR" "$RW_DMG" || die "hdiutil attach failed"
SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
LAYOUT_OK=0
if osascript >/dev/null 2>&1 <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLNAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 560}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "$APP_NAME" of container window to {170, 220}
    set position of item "Applications" of container window to {490, 220}
    set position of item "Installation Instructions.md" of container window to {330, 360}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
then LAYOUT_OK=1; fi
chmod -Rf go-w "$MOUNT_DIR" 2>/dev/null || true
sync
hdiutil detach -quiet "$MOUNT_DIR" || hdiutil detach -quiet -force "$MOUNT_DIR" || die "hdiutil detach failed"
hdiutil convert -quiet "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG" || die "hdiutil convert failed"
rm -f "$RW_DMG"
if [ "$LAYOUT_OK" = "1" ]; then
  step_ok "DMG created with Finder window layout and background ($DMG)"
else
  step_warn "DMG created, but Finder layout AppleScript failed (icons use default positions)"
fi

# ---------- 8. Signing of DMG ----------
if [ "$SIGN_IDENTITY" != "-" ]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG" || die "DMG signing failed"
  step_ok "DMG signed with $SIGN_IDENTITY"
else
  step_skip "DMG signing (no Developer ID identity configured; app is ad-hoc signed)"
fi

# ---------- 9/10. Notarization ----------
NOTARIZED="no"
NOTARY_ARGS=()
if [ -n "${NEXUS_NOTARY_PROFILE:-}" ]; then
  NOTARY_ARGS=(--keychain-profile "$NEXUS_NOTARY_PROFILE")
elif [ -n "${NEXUS_APPLE_ID:-}" ] && [ -n "${NEXUS_TEAM_ID:-}" ] && [ -n "${NEXUS_APP_PASSWORD:-}" ]; then
  NOTARY_ARGS=(--apple-id "$NEXUS_APPLE_ID" --team-id "$NEXUS_TEAM_ID" --password "$NEXUS_APP_PASSWORD")
fi
if [ ${#NOTARY_ARGS[@]} -gt 0 ]; then
  [ "$SIGN_IDENTITY" != "-" ] || die "notarization requires a Developer ID signing identity"
  command -v xcrun >/dev/null && xcrun --find notarytool >/dev/null 2>&1 || die "notarytool unavailable (requires Xcode or recent Command Line Tools)"
  NOTARY_OUT="$(xcrun notarytool submit "$DMG" "${NOTARY_ARGS[@]}" --wait --output-format json)" || die "notarytool submit failed"
  echo "$NOTARY_OUT" > "$ROOT/dist/notary-result.json"
  STATUS="$(echo "$NOTARY_OUT" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))')"
  [ "$STATUS" = "Accepted" ] || die "notarization status: $STATUS (see dist/notary-result.json)"
  xcrun stapler staple "$DMG" || die "stapling failed"
  xcrun stapler validate "$DMG" || die "staple validation failed"
  NOTARIZED="yes"
  step_ok "notarized by Apple (status Accepted) and ticket stapled"
else
  step_skip "notarization (no notary credentials configured) — users allow the first launch once (macOS 15+: Privacy & Security > Open Anyway; macOS 14: right-click > Open)"
fi

# ---------- 11. ZIP + docs ----------
ditto -c -k --sequesterRsrc --keepParent "$APP_BUILT" "$ZIP" || die "zip creation failed"
cp "$ROOT/docs/INSTALLATION.md" "$RELEASE/INSTALLATION.md"
sed -e "s/__VERSION__/$VERSION/g" -e "s/__DATE__/$(date +%Y-%m-%d)/g" \
    -e "s/__NOTARIZED__/$NOTARIZED/g" -e "s/__SIGNING__/${SIGN_IDENTITY//\//\\/}/g" \
    "$ROOT/docs/RELEASE_NOTES.template.md" > "$RELEASE/RELEASE_NOTES.md"
step_ok "ZIP distribution and release documents written"

# ---------- 12. Checksums ----------
( cd "$RELEASE" && shasum -a 256 NexusDownloadManager.dmg NexusDownloadManager-ARM64.zip > SHA256SUMS.txt ) || die "checksum generation failed"
step_ok "SHA-256 checksums generated"

# ---------- 13. Verification ----------
if "$ROOT/scripts/verify-release.sh" > "$ROOT/dist/verify.log" 2>&1; then
  step_ok "verify-release.sh passed ($(grep -c '^\[PASS\]' "$ROOT/dist/verify.log") checks)"
else
  cat "$ROOT/dist/verify.log" >&2
  die "verify-release.sh failed"
fi
cp "$ROOT/dist/verify.log" "$RELEASE/verify.log" 2>/dev/null || true

write_report
rm -f "$RELEASE/verify.log"
echo
cat "$REPORT"
echo
echo "DMG: $DMG ($(du -h "$DMG" | awk '{print $1}'))"
