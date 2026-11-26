#!/bin/bash
# QA cycle helper: build the app from source, then install it through scripts/install-latest.sh,
# the single install path (verified swap, launch check with rollback, exactly one installed Nexus
# app, previous build kept as a verified .zip in dist/backups/apps). Extra options are passed on,
# e.g. --dry-run.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
./scripts/build-app.sh > dist/build-app.log 2>&1 || { tail -20 dist/build-app.log; exit 1; }
NEW=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$ROOT/dist/build/NexusDownloadManager.app/Contents/Info.plist")
./scripts/install-latest.sh --app "$ROOT/dist/build/NexusDownloadManager.app" "$@"
case " $* " in *" --dry-run "*) exit 0 ;; esac   # a dry run installs nothing: no history line
echo "$(date '+%Y-%m-%d %H:%M') build $NEW installed from $(git rev-parse --short HEAD) (QA, via install-latest.sh)" >> dist/build-history.log
