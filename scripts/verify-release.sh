#!/usr/bin/env bash
# Verifies the release artifacts in dist/release (or the directory given as $1).
# Every check prints [PASS] or [FAIL]; the script exits non-zero if any check fails.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE="${1:-$ROOT/dist/release}"
DMG="$RELEASE/NexusDownloadManager.dmg"
BUNDLE_ID="com.nexusdm.NexusDownloadManager"
FAILS=0
pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*"; FAILS=$((FAILS + 1)); }
info() { echo "[INFO] $*"; }

[ -f "$DMG" ] && pass "DMG exists ($(du -h "$DMG" | awk '{print $1}'))" || { fail "DMG missing at $DMG"; exit 1; }
hdiutil verify -quiet "$DMG" >/dev/null 2>&1 && pass "DMG checksum/structure verified (hdiutil verify)" || fail "hdiutil verify failed"

MNT="$(mktemp -d /tmp/nexus-verify.XXXXXX)"
if hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$MNT" "$DMG"; then
  pass "DMG mounts read-only"
else
  fail "DMG cannot be mounted"; exit 1
fi
cleanup() { hdiutil detach -quiet "$MNT" >/dev/null 2>&1 || hdiutil detach -quiet -force "$MNT" >/dev/null 2>&1; rmdir "$MNT" 2>/dev/null; }
trap cleanup EXIT

APP="$MNT/NexusDownloadManager.app"
[ -d "$APP" ] && pass "application bundle present in DMG" || fail "NexusDownloadManager.app missing from DMG"
[ -L "$MNT/Applications" ] && [ "$(readlink "$MNT/Applications")" = "/Applications" ] && pass "Applications shortcut present" || fail "Applications symlink missing"
[ -f "$MNT/.background/background.tiff" ] && pass "background artwork present" || fail "background artwork missing"
[ -f "$MNT/Installation Instructions.md" ] && pass "installation instructions present" || fail "installation instructions missing"
[ -f "$MNT/.DS_Store" ] && pass "Finder layout (.DS_Store) present" || info "no .DS_Store (default Finder layout)"

EXE="$APP/Contents/MacOS/NexusDownloadManager"
if [ -x "$EXE" ]; then
  ARCHS="$(lipo -archs "$EXE")"
  echo "$ARCHS" | grep -qw arm64 && pass "executable architecture: $ARCHS" || fail "executable not arm64 ($ARCHS)"
  file "$EXE" | grep -q "Mach-O" && pass "executable is Mach-O" || fail "executable is not Mach-O"
else
  fail "main executable missing"
fi
BID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null)"
[ "$BID" = "$BUNDLE_ID" ] && pass "bundle identifier $BID" || fail "bundle identifier '$BID' != $BUNDLE_ID"
VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null)"
EXPECTED_VER="$(tr -d '[:space:]' < "$ROOT/VERSION")"
[ "$VER" = "$EXPECTED_VER" ] && pass "version $VER" || fail "version '$VER' != $EXPECTED_VER"
MINOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist" 2>/dev/null)"
[ "$MINOS" = "14.0" ] && pass "minimum macOS $MINOS" || fail "LSMinimumSystemVersion '$MINOS'"

for res in Contents/Resources/AppIcon.icns Contents/MacOS/nexus-native-host \
           Contents/Resources/BrowserExtensions/chrome/manifest.json \
           Contents/Resources/BrowserExtensions/firefox/manifest.json \
           Contents/Resources/BrowserExtensions/safari/manifest.json \
           Contents/PlugIns/NexusSafariExtension.appex/Contents/Info.plist; do
  [ -e "$APP/$res" ] && pass "resource $res" || fail "missing resource $res"
done
# No development artefacts or secrets.
if find "$APP" \( -name "*.swiftmodule" -o -name "*.dSYM" -o -name "*.pem" -o -name "*.p12" -o -name ".env" -o -name "*.key" \) | grep -q .; then
  fail "development artefacts or key material found in bundle"
else
  pass "no development artefacts or key material in bundle"
fi

if codesign --verify --deep --strict "$APP" 2>/dev/null; then
  SIGNER="$(codesign -dv "$APP" 2>&1 | awk -F= '/^Authority=/{print $2}' | head -1)"
  if [ -z "$SIGNER" ]; then
    pass "code signature valid (ad-hoc signature; not Developer ID)"
  else
    pass "code signature valid (signed by: $SIGNER)"
  fi
  SIGN_INFO="$(codesign -dv "$APP" 2>&1)"
  if grep -q "flags=.*runtime" <<<"$SIGN_INFO"; then pass "hardened runtime enabled"; else fail "hardened runtime not enabled"; fi
else
  fail "code signature invalid"
fi
if codesign --verify "$DMG" 2>/dev/null; then pass "DMG signature valid"; else info "DMG is not signed (requires Developer ID identity)"; fi

if command -v xcrun >/dev/null && xcrun --find stapler >/dev/null 2>&1 && xcrun stapler validate "$DMG" >/dev/null 2>&1; then
  pass "notarization ticket stapled to DMG"
else
  info "DMG is NOT notarized (no stapled ticket)"
fi
SPCTL="$(spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | head -2 | tr '\n' ' ')"
info "Gatekeeper assessment of DMG: $SPCTL"
SPCTL_APP="$(spctl -a -t exec -vv "$APP" 2>&1 | head -2 | tr '\n' ' ')"
info "Gatekeeper assessment of app: $SPCTL_APP"

if [ -f "$RELEASE/SHA256SUMS.txt" ]; then
  if (cd "$RELEASE" && shasum -a 256 -c SHA256SUMS.txt >/dev/null 2>&1); then
    pass "SHA-256 checksums match"
  else
    fail "SHA-256 checksum mismatch"
  fi
else
  fail "SHA256SUMS.txt missing"
fi
for f in RELEASE_NOTES.md INSTALLATION.md NexusDownloadManager-ARM64.zip; do
  [ -f "$RELEASE/$f" ] && pass "$f present" || fail "$f missing"
done

echo
if [ "$FAILS" -eq 0 ]; then echo "verify-release: ALL CHECKS PASSED"; else echo "verify-release: $FAILS CHECK(S) FAILED"; fi
[ "$FAILS" -eq 0 ]
