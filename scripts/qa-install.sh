#!/bin/bash
# QA cycle helper: build the app, back up the installed copy (versioned), install, relaunch.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
APP=/Applications/NexusDownloadManager.app
./scripts/build-app.sh > dist/build-app.log 2>&1 || { tail -20 dist/build-app.log; exit 1; }
NEW=$(defaults read "$ROOT/dist/build/NexusDownloadManager.app/Contents/Info" CFBundleVersion)
if [ -d "$APP" ]; then
  OLD=$(defaults read "$APP/Contents/Info" CFBundleVersion)
  mkdir -p dist/backups; [ -d "dist/backups/NexusDownloadManager-1.0.0-build$OLD.app" ] || ditto "$APP" "dist/backups/NexusDownloadManager-1.0.0-build$OLD.app"
fi
osascript -e 'tell application id "com.nexusdm.NexusDownloadManager" to quit' 2>/dev/null || true
for i in $(seq 1 30); do pgrep -f "$APP/Contents/MacOS/NexusDownloadManager" >/dev/null || break; sleep 0.5; done
# An open dialog can refuse Quit; never replace the bundle under a running copy.
if pgrep -f "$APP/Contents/MacOS/NexusDownloadManager" >/dev/null; then
  echo "Nexus is still running (an open dialog may have blocked Quit); close it and run again" >&2; exit 1
fi
rm -rf "$APP"; ditto dist/build/NexusDownloadManager.app "$APP"
codesign --verify --deep --strict "$APP"
open "$APP"; sleep 3
echo "installed build $NEW (backup of build ${OLD:-none} kept in dist/backups), running pid $(pgrep -f "$APP/Contents/MacOS/NexusDownloadManager")"
echo "$(date '+%Y-%m-%d %H:%M') build $NEW installed from $(git rev-parse --short HEAD)" >> dist/build-history.log
