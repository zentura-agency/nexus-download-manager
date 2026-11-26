#!/bin/bash
# shellcheck disable=SC2034  # variables are read inside the eval'd check expressions
# Regression tests for scripts/install-latest.sh. They run against fake Nexus bundles in a throwaway
# sandbox (never /Applications, never the real Nexus data or processes) and unregister the fakes
# from Launch Services afterwards. Takes about 3 minutes (one case waits out the 60 s launch check).
#   scripts/tests/install-latest/run.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; R="$(cd "$HERE/../../.." && pwd)"
SB="$(mktemp -d /tmp/nxi.XXXXXX)"; SB="$(cd "$SB" && pwd -P)"; LOGS="$SB/logs"; SOCK="$SB/s.sock"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
finish() {
  pkill -f "$SB/" 2>/dev/null; sleep 1
  "$LSREGISTER" -dump 2>/dev/null | awk '/^path:/{p=$0;sub(/^path:[ \t]*/,"",p);sub(/ \(0x[0-9a-f]+\)$/,"",p)} /^identifier:/&&/com.nexusdm.NexusDownloadManager$/{print p}' \
    | grep -F "$SB/" | sort -u | while IFS= read -r p; do "$LSREGISTER" -u "$p"; done
  rm -rf "$SB"
}
trap finish EXIT
mkdir -p "$LOGS"
export NEXUS_FAKE_BIN="$SB/NexusDownloadManager"
swiftc -O -o "$NEXUS_FAKE_BIN" "$HERE/FakeNexus.swift" || { echo "could not build the fake app"; exit 1; }
B="$SB/box"
mk() { "$HERE/make-fake-app.sh" "$1" "$2" "$3" "$SOCK" "$B/data"; }
inst() { "$R/scripts/install-latest.sh" --target "$B/Applications" --search "$B/Applications:$B/UserApps" --backups "$B/backups" \
  --report-dir "$B/reports" --data-dir "$B/data" --ipc-socket "$SOCK" --proc-scope "$B" --no-lsregister "$@"; }
build() { /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$1/Contents/Info.plist" 2>/dev/null || echo none; }
PASS=0; FAIL=0
check() { if eval "$2"; then echo "  PASS: $1"; PASS=$((PASS+1)); else echo "  FAIL: $1   [$2]"; FAIL=$((FAIL+1)); fi; }
reset() { pkill -f "$B/" 2>/dev/null; sleep 1; rm -rf "$B"; mkdir -p "$B/Applications" "$B/UserApps" "$B/backups" "$B/data/Backups" "$B/src"; echo "db-v1" > "$B/data/database.sqlite"; }
I="$B/Applications/NexusDownloadManager.app"
echo "T1 fresh install, launch verified"; reset
mk "$B/src/v81.app" 81 good; cp -R "$B/src/v81.app" "$B/src/NexusDownloadManager.app"
inst --app "$B/src/v81.app" > $LOGS/t1.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "build 81 installed" '[ "$(build "$I")" = 81 ]'; check "running" '[ -n "$(pgrep -f "$I/Contents/MacOS")" ]'
check "launch verified line" 'grep -q "launch verified: pid" $LOGS/t1.log'

echo "T2 upgrade 81->86 while 81 runs: 81 quit by pid, archived, db snapshot kept, 86 verified"
mk "$B/src/v86.app" 86 good; old=$(pgrep -f "$I/Contents/MacOS")
inst --app "$B/src/v86.app" > $LOGS/t2.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "build 86" '[ "$(build "$I")" = 86 ]'; check "old pid gone" '! kill -0 $old 2>/dev/null'
check "81 archive by code hash" 'ls $B/backups/apps/NexusDownloadManager-1.0.0-build81-*.app.zip >/dev/null'
check "sha256 file" 'ls $B/backups/apps/*build81*.sha256 >/dev/null && (cd $B/backups/apps && shasum -a 256 -c *build81*.sha256 >/dev/null)'
check "db snapshot exists" 'ls -d $B/data/Backups/pre-install-* >/dev/null'
check "no .previous left" '[ ! -e "$B/Applications/.NexusDownloadManager.app.previous" ]'
check "exactly one" 'grep -q "RESULT: exactly one" $LOGS/t2.log'

echo "T3 crash build 87 -> rollback to 86, db restored, 86 relaunched"
mk "$B/src/v87.app" 87 crash
inst --app "$B/src/v87.app" > $LOGS/t3.log 2>&1; rc=$?
check "rc 1" '[ $rc = 1 ]'; check "86 back" '[ "$(build "$I")" = 86 ]'
check "db restored" 'grep -q "database restored" $LOGS/t3.log && [ "$(head -c 999999 $B/data/database.sqlite | grep -c touched-by-87)" = 0 ]'
check "86 relaunched+verified" 'grep -q "previous build relaunched and verified" $LOGS/t3.log'
check "no hidden leftovers" '[ -z "$(ls -A $B/Applications | grep "^\.")" ]'

echo "T5 interrupt right after swap -> EXIT trap restores 86"
mk "$B/src/v88.app" 88 good
inst --app "$B/src/v88.app" --simulate-interrupt > $LOGS/t5.log 2>&1; rc=$?
check "rc 130" '[ $rc = 130 ]'; check "86 back" '[ "$(build "$I")" = 86 ]'; check "stopped-before-verified line" 'grep -q "stopped before the new build was verified" $LOGS/t5.log'
check "no hidden leftovers" '[ -z "$(ls -A $B/Applications | grep "^\.")" ]'

echo "T6 leftovers from a killed run: .previous=86, installed missing -> recovered, then 88 installed"
pkill -f "$B/"; sleep 1; mv "$I" "$B/Applications/.NexusDownloadManager.app.previous"; mk "$B/Applications/.NexusDownloadManager.app.installing" 87 good
inst --app "$B/src/v88.app" --no-launch > $LOGS/t6.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "88 installed" '[ "$(build "$I")" = 88 ]'; check "recovery logged" 'grep -q "putting back the last known-good build 86" $LOGS/t6.log'
check "86 archived during install" 'ls $B/backups/apps/*build86-*.zip >/dev/null'
check "no hidden leftovers" '[ -z "$(ls -A $B/Applications | grep "^\.")" ]'

echo "T7 running duplicate named with parentheses in UserApps -> quit by pid, archived, removed; installed keeps running"
inst --app "$B/src/v88.app" > /dev/null 2>&1   # identical: launches installed since not running
mk "$B/UserApps/Nexus (1).app" 70 good; open -n -g "$B/UserApps/Nexus (1).app"; sleep 2
dup=$(pgrep -f "$B/UserApps/Nexus"); main=$(pgrep -f "$I/Contents/MacOS")
inst --app "$B/src/v88.app" > $LOGS/t7.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "dup existed" '[ -n "$dup" ] && [ -n "$main" ]'; check "dup pid gone" '! kill -0 $dup 2>/dev/null'
check "installed pid still alive" 'kill -0 $main 2>/dev/null'; check "dup removed" '[ ! -e "$B/UserApps/Nexus (1).app" ]'
check "dup archived" 'ls $B/backups/apps/*build70-*.zip >/dev/null'; check "identical shortcut" 'grep -q "already installed and identical" $LOGS/t7.log'

echo "T8 same build number, different content -> both archived under different names"
mk "$B/backups/NexusDownloadManager-1.0.0-build90.app" 90 good; mk "$B/backups/NexusDownloadManager-1.0.0-build90b.app" 90 crash
inst --archive-backups-only > $LOGS/t8.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "two build90 archives" '[ "$(ls $B/backups/apps/*build90-*.app.zip | wc -l | tr -d " ")" = 2 ]'
check ".app backups gone" '[ -z "$(ls -d $B/backups/*.app 2>/dev/null)" ]'
mk "$B/backups/NexusDownloadManager-1.0.0-build90.app" 90 good; mkdir -p "$B/backups/Other.app"
inst --archive-backups-only > $LOGS/t8b.log 2>&1
check "re-run reuses matching archive" 'grep -q "archive exists and matches" $LOGS/t8b.log && [ "$(ls $B/backups/apps/*build90-*.app.zip | wc -l | tr -d " ")" = 2 ]'
check "non-Nexus .app skipped" 'grep -q "skipped (not a Nexus app)" $LOGS/t8b.log && [ -d "$B/backups/Other.app" ]'

reset; mk "$B/src/v86.app" 86 good; inst --app "$B/src/v86.app" --no-launch >/dev/null 2>&1

echo "T4 build whose IPC socket never comes up -> rollback after 60 s"
mk "$B/src/v89.app" 89 nosocket; t0=$(date +%s)
inst --app "$B/src/v89.app" > $LOGS/t4.log 2>&1; rc=$?
check "rc 1" '[ $rc = 1 ]'; check "86 back" '[ "$(build "$I")" = 86 ]'; check "socket reason" 'grep -q "IPC socket did not come up within 60 s" $LOGS/t4.log'
check "89 not running" '[ -z "$(pgrep -f "$B/Applications/.*89")" ]'; echo "   took $(( $(date +%s)-t0 )) s"

echo "T9 --target alone: SEARCH is the target, never /Applications"
out=$("$R/scripts/install-latest.sh" --target "$B/Applications" --backups "$B/backups" --data-dir "$B/data" --ipc-socket "$SOCK" --proc-scope "$B" --no-lsregister --no-launch --dry-run --app "$B/src/v86.app" 2>&1)
check "search = target" 'echo "$out" | grep -q "other locations checked: $B/Applications$"'
check "real /Applications not mentioned as a copy" '! echo "$out" | grep -q "/Applications/NexusDownloadManager.app" || echo "$out" | grep -q "$B/Applications/NexusDownloadManager.app"'

echo "T10 identical build, not running -> launch check still done"
pkill -f "$B/"; sleep 1
inst --app "$B/src/v86.app" > $LOGS/t10.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "launch verified" 'grep -q "launch verified: pid" $LOGS/t10.log'

echo "T11 quarantined app refused, nothing changed"
mk "$B/src/vq.app" 91 good; xattr -w com.apple.quarantine "0081;00000000;Test;" "$B/src/vq.app"
inst --app "$B/src/vq.app" > $LOGS/t11.log 2>&1; rc=$?
check "rc 1" '[ $rc = 1 ]'; check "quarantine message" 'grep -q "quarantined" $LOGS/t11.log'; check "86 still" '[ "$(build "$I")" = 86 ]'

echo "T12 DMG: verified install, then tampered checksum refused"
mkdir -p "$B/rel/stage"; mk "$B/rel/stage/NexusDownloadManager.app" 92 good
hdiutil create -quiet -fs HFS+ -volname NexusT -srcfolder "$B/rel/stage" -format UDZO "$B/rel/NexusDownloadManager.dmg"
(cd "$B/rel" && shasum -a 256 NexusDownloadManager.dmg > SHA256SUMS.txt)
inst --dmg "$B/rel/NexusDownloadManager.dmg" > $LOGS/t12.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "92 installed" '[ "$(build "$I")" = 92 ]'; check "sha line" 'grep -q "matches SHA256SUMS.txt" $LOGS/t12.log'
check "dmg detached" '! mount | grep -q nexus-install'
c=$(head -c1 "$B/rel/SHA256SUMS.txt"); n=f; [ "$c" = f ] && n=0; sed -i "" "s/^./$n/" "$B/rel/SHA256SUMS.txt"
inst --dmg "$B/rel/NexusDownloadManager.dmg" > $LOGS/t12b.log 2>&1; rc=$?
check "tampered rc 1" '[ $rc = 1 ]'; check "mismatch msg" 'grep -q "checksum mismatch" $LOGS/t12b.log'; check "92 still" '[ "$(build "$I")" = 92 ]'

echo "T13 dry run changes nothing"
mk "$B/UserApps/NexusDownloadManager.app" 60 good; mk "$B/backups/NexusDownloadManager-1.0.0-build50.app" 50 good
before=$(find "$B/Applications" "$B/UserApps" "$B/backups" "$B/data" | sort | shasum)
inst --app "$B/src/v86.app" --dry-run > $LOGS/t13.log 2>&1; rc=$?
after=$(find "$B/Applications" "$B/UserApps" "$B/backups" "$B/data" | sort | shasum)
check "rc 0" '[ $rc = 0 ]'; check "tree unchanged" '[ "$before" = "$after" ]'; check "would remove dup" 'grep -q "would remove" $LOGS/t13.log'

echo "T14 a damaged installed app (broken signature) can still be replaced"
pkill -f "$B/"; sleep 1; echo x >> "$I/Contents/Resources/mode"
inst --app "$B/src/v86.app" > $LOGS/t14.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "86 installed" '[ "$(build "$I")" = 86 ]'; check "dup in UserApps removed" '[ ! -e "$B/UserApps/NexusDownloadManager.app" ]'
check "damaged 92 archived" 'ls $B/backups/apps/*build92-*.zip >/dev/null'

echo "T15 a non-Nexus app at the target is refused"
pkill -f "$B/"; sleep 1; rm -rf "$I"; mkdir -p "$I/Contents"; printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.other</string></dict></plist>' > "$I/Contents/Info.plist"
inst --app "$B/src/v86.app" > $LOGS/t15.log 2>&1; rc=$?
check "rc 1" '[ $rc = 1 ]'; check "msg" 'grep -q "is not a Nexus app; not touching it" $LOGS/t15.log'; check "other app intact" '[ -f "$I/Contents/Info.plist" ]'

echo "T16 backup with a different folder name but the same content reuses the installed app's archive"
reset; mk "$B/src/v81.app" 81 good; inst --app "$B/src/v81.app" --no-launch > /dev/null 2>&1
mk "$B/src/v86.app" 86 good; cp -R "$I" "$B/backups/NexusDownloadManager-1.0.0-build81.app"
inst --app "$B/src/v86.app" --no-launch > $LOGS/t16.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "one build81 archive" '[ "$(ls $B/backups/apps/*build81*.app.zip | wc -l | tr -d " ")" = 1 ]'
check "matched by content" 'grep -q "archive exists and matches" $LOGS/t16.log'
echo "T17 same name, different content still gets its own archive"
mk "$B/backups/NexusDownloadManager-1.0.0-build81.app" 81 crash
inst --archive-backups-only > $LOGS/t17.log 2>&1; rc=$?
check "rc 0" '[ $rc = 0 ]'; check "two build81 archives" '[ "$(ls $B/backups/apps/*build81*.app.zip | wc -l | tr -d " ")" = 2 ]'
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
