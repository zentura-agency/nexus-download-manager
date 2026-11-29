#!/usr/bin/env bash
# Builds NexusDownloadManager.app (Release, arm64) from the Swift package.
#
# Output: dist/build/NexusDownloadManager.app
#
# Environment:
#   NEXUS_SIGN_IDENTITY   codesign identity ("Developer ID Application: …"). Default "-" (ad-hoc).
#   NEXUS_SPARKLE_FEED_URL / NEXUS_SPARKLE_PUBLIC_KEY   enable Sparkle updates (optional).
#   NEXUS_BUILD_NUMBER    override CFBundleVersion (default: git commit count).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Update feed and public update key (public values; see scripts/release.config).
# shellcheck source=release.config
[ -f "$ROOT/scripts/release.config" ] && . "$ROOT/scripts/release.config"
cd "$ROOT"

ARCH="arm64"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="${NEXUS_BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
SIGN_IDENTITY="${NEXUS_SIGN_IDENTITY:--}"
BUNDLE_ID="com.nexusdm.NexusDownloadManager"
SAFARI_EXT_ID="com.nexusdm.NexusDownloadManager.SafariExtension"
OUT="$ROOT/dist/build"
APP="$OUT/NexusDownloadManager.app"
TOOLS="$ROOT/.build/tools"
ASSETS="$ROOT/.build/assets"

log() { printf '\033[1;34m[build-app]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[build-app] error:\033[0m %s\n' "$*" >&2; exit 1; }

[ -f "$ROOT/Vendor/libtorrent/lib/libtorrent-rasterbar.a" ] || die "vendor libraries missing — run scripts/build-vendor.sh"

log "version $VERSION ($BUILD_NUMBER), arch $ARCH, identity '$SIGN_IDENTITY'"

# ---------- Swift products ----------
log "compiling Release products"
run_logged() { # runs "$@", shows output (minus a harmless CLT linker warning), returns its exit code
  local log; log="$(mktemp)"
  if "$@" >"$log" 2>&1; then rc=0; else rc=$?; fi
  grep -v "search path '/Library/Developer/CommandLineTools/Developer" "$log" >&2 || true
  rm -f "$log"
  return $rc
}
run_logged swift build -c release --arch "$ARCH" --product NexusDownloadManager || die "swift build (NexusDownloadManager) failed"
run_logged swift build -c release --arch "$ARCH" --product nexus-native-host || die "swift build (nexus-native-host) failed"
BIN="$(swift build -c release --arch "$ARCH" --show-bin-path)"
[ -x "$BIN/NexusDownloadManager" ] || die "NexusDownloadManager binary not built"
[ -x "$BIN/nexus-native-host" ] || die "nexus-native-host binary not built"

# ---------- Assets ----------
log "generating icon and artwork"
mkdir -p "$TOOLS"
if [ ! -x "$TOOLS/generate-assets" ] || [ "$ROOT/scripts/tools/generate-assets.swift" -nt "$TOOLS/generate-assets" ]; then
  run_logged swiftc -O -o "$TOOLS/generate-assets" "$ROOT/scripts/tools/generate-assets.swift" || die "asset generator failed to compile"
fi
[ -x "$TOOLS/generate-assets" ] || die "asset generator failed to compile"
rm -rf "$ASSETS" && "$TOOLS/generate-assets" "$ASSETS" "$VERSION" >/dev/null
iconutil -c icns "$ASSETS/AppIcon.iconset" -o "$ASSETS/AppIcon.icns"

# ---------- Browser extensions ----------
log "assembling browser extensions"
[ -x "$ROOT/BrowserExtensions/build-extensions.sh" ] || die "BrowserExtensions/build-extensions.sh missing"
"$ROOT/BrowserExtensions/build-extensions.sh" >&2
for b in chrome firefox safari; do
  [ -f "$ROOT/BrowserExtensions/dist/$b/manifest.json" ] || die "extension dist for $b missing"
done

# ---------- Bundle layout ----------
log "assembling bundle at $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" "$APP/Contents/PlugIns"
cp "$BIN/NexusDownloadManager" "$APP/Contents/MacOS/NexusDownloadManager"
cp "$BIN/nexus-native-host" "$APP/Contents/MacOS/nexus-native-host"
cp "$ASSETS/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Resources/BrowserExtensions"
for b in chrome firefox safari; do
  cp -R "$ROOT/BrowserExtensions/dist/$b" "$APP/Contents/Resources/BrowserExtensions/$b"
done
for doc in BROWSER_INTEGRATION.md; do
  [ -f "$ROOT/docs/$doc" ] && cp "$ROOT/docs/$doc" "$APP/Contents/Resources/$doc"
done
# SwiftPM resource bundles of dependencies (e.g. GRDB privacy manifest)
for bundle in "$BIN"/*.bundle; do
  [ -e "$bundle" ] || continue
  cp -R "$bundle" "$APP/Contents/Resources/"
done
# Sparkle framework (linked dynamically by the app)
if [ -d "$BIN/Sparkle.framework" ]; then
  ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
fi
if otool -L "$APP/Contents/MacOS/NexusDownloadManager" | grep -q Sparkle.framework; then
  [ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || die "app links Sparkle but framework not found in $BIN"
fi

# Info.plist
PLIST="$APP/Contents/Info.plist"
sed -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD__/$BUILD_NUMBER/g" "$ROOT/Resources/Info.plist" > "$PLIST"
if [ -n "${NEXUS_SPARKLE_FEED_URL:-}" ] && [ -n "${NEXUS_SPARKLE_PUBLIC_KEY:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :SUFeedURL $NEXUS_SPARKLE_FEED_URL" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $NEXUS_SPARKLE_PUBLIC_KEY" "$PLIST"
  log "Sparkle updates enabled (feed $NEXUS_SPARKLE_FEED_URL)"
else
  /usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "$PLIST"
  /usr/libexec/PlistBuddy -c "Delete :SUPublicEDKey" "$PLIST"
  log "Sparkle feed not configured — updater disabled (app fully functional without it)"
fi
plutil -lint "$PLIST" >/dev/null || die "Info.plist invalid"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# ---------- Safari web extension (app extension) ----------
SAFARI_SRC="$ROOT/BrowserExtensions/safari/Handler"
APPEX="$APP/Contents/PlugIns/NexusSafariExtension.appex"
if [ -f "$SAFARI_SRC/SafariWebExtensionHandler.swift" ]; then
  log "building Safari extension"
  mkdir -p "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"
  run_logged swiftc -O -parse-as-library -application-extension -module-name NexusSafariExtension \
    -target "$ARCH-apple-macos14.0" -swift-version 6 -framework SafariServices -framework AppKit \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$APPEX/Contents/MacOS/NexusSafariExtension" "$SAFARI_SRC/SafariWebExtensionHandler.swift" \
    || die "Safari extension failed to compile"
  [ -x "$APPEX/Contents/MacOS/NexusSafariExtension" ] || die "Safari extension failed to compile"
  sed -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD__/$BUILD_NUMBER/g" "$SAFARI_SRC/Info.plist" > "$APPEX/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APPEX/Contents/Info.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APPEX/Contents/Info.plist" 2>/dev/null || true
  plutil -lint "$APPEX/Contents/Info.plist" >/dev/null || die "Safari extension Info.plist invalid"
  # Web extension resources live in the appex Resources directory.
  ditto "$ROOT/BrowserExtensions/dist/safari" "$APPEX/Contents/Resources"
else
  die "Safari extension handler source missing at $SAFARI_SRC"
fi

# ---------- Code signing (inside-out) ----------
log "code signing"
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ]; then
  SIGN_ARGS+=(--options runtime --timestamp)
else
  SIGN_ARGS+=(--options runtime)
fi
if [ -d "$APP/Contents/Frameworks/Sparkle.framework" ]; then
  FW="$APP/Contents/Frameworks/Sparkle.framework"
  for item in "$FW"/Versions/B/XPCServices/*.xpc "$FW"/Versions/B/Autoupdate "$FW"/Versions/B/Updater.app; do
    [ -e "$item" ] && codesign "${SIGN_ARGS[@]}" "$item"
  done
  codesign "${SIGN_ARGS[@]}" "$FW"
fi
codesign "${SIGN_ARGS[@]}" --entitlements "$SAFARI_SRC/Extension.entitlements" "$APPEX"
codesign "${SIGN_ARGS[@]}" --entitlements "$ROOT/Resources/NativeHost.entitlements" \
  --identifier "com.nexusdm.native_host" "$APP/Contents/MacOS/nexus-native-host"
APP_ENTITLEMENTS="$ROOT/Resources/NexusDownloadManager.entitlements"
if [ "$SIGN_IDENTITY" = "-" ]; then
  # Ad-hoc signatures carry no Team ID, and Hardened Runtime library validation rejects
  # ad-hoc-signed frameworks (the embedded Sparkle.framework). Ad-hoc builds therefore add
  # com.apple.security.cs.disable-library-validation; Developer ID builds keep full validation.
  APP_ENTITLEMENTS="$OUT/NexusDownloadManager.adhoc.entitlements"
  cp "$ROOT/Resources/NexusDownloadManager.entitlements" "$APP_ENTITLEMENTS"
  /usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$APP_ENTITLEMENTS"
  log "ad-hoc signing: library validation relaxed for the embedded Sparkle framework"
fi
codesign "${SIGN_ARGS[@]}" --entitlements "$APP_ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP" >&2 || die "code signature verification failed"

log "built $APP"
echo "$APP"
