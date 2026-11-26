#!/usr/bin/env bash
# Nexus Download Manager — install the latest approved build so that exactly ONE Nexus app is
# installed on this Mac. Every install (release or QA) goes through this script.
#
#   scripts/install-latest.sh                   install dist/release/NexusDownloadManager.dmg
#                                                (SHA-256 checked against dist/release/SHA256SUMS.txt)
#   scripts/install-latest.sh --dmg PATH        install another DMG (its SHA256SUMS.txt must be next to it)
#   scripts/install-latest.sh --app PATH        install an .app (QA builds from dist/build; no DMG checksum)
#   scripts/install-latest.sh --dry-run         show every step, change nothing
#   scripts/install-latest.sh --archive-backups-only   only convert .app backups to verified .zip archives
#
# Order (the working app is never removed before the new one has proved itself):
#   0. recover from an interrupted earlier run (puts the last known-good app back first)
#   1. verify the artifact: checksum, bundle id, version/build, code signature, arm64, no quarantine
#   2. archive the installed app as a verified .zip in dist/backups/apps (named by build and code
#      hash, and compared file by file with the app, so a different binary is never mistaken for it)
#   3. quit every running Nexus, wherever it runs from (refuses to continue if one won't quit), and
#      snapshot the database, so a rollback can undo a migration the new build makes
#   4. stage the new app next to the installed one and swap them with renames
#   5. launch the new app and verify it: its own process stays up, and its IPC socket comes up
#      -> on any failure, an error or an interruption (Ctrl-C, closed terminal): put the previous
#         app and database back, relaunch it and check that it runs, exit non-zero
#   6. remove other installed Nexus copies (bundle id checked; each archived first)
#   7. turn .app backups into verified .zip archives, so macOS can't launch or route links to them,
#      and unregister every non-installed copy from Launch Services (matched by bundle id)
#   8. verify exactly one installed Nexus app remains, with the expected build; write a report
#
# Options for tests: --target DIR (default /Applications), --search DIRS (colon-separated install
# locations scanned for other copies; default "/Applications:$HOME/Applications", or only DIR when
# --target is given), --backups DIR (default dist/backups), --data-dir DIR (Nexus data folder whose
# database is snapshotted), --ipc-socket PATH, --proc-scope DIR (only handle Nexus processes running
# from inside DIR), --no-launch, --no-lsregister, --report-dir DIR, --simulate-launch-failure,
# --simulate-interrupt.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_ID="com.nexusdm.NexusDownloadManager"
APP_NAME="NexusDownloadManager.app"
EXE_NAME="NexusDownloadManager"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
PLISTBUDDY="/usr/libexec/PlistBuddy"

DMG="$ROOT/dist/release/NexusDownloadManager.dmg"
SRC_APP=""
TARGET="/Applications"
SEARCH=""
BACKUPS="$ROOT/dist/backups"
REPORT_DIR="$ROOT/dist/install-reports"
DATA_DIR="$HOME/Library/Application Support/NexusDownloadManager"
IPC_SOCKET=""
PROC_SCOPE=""
DRY_RUN=0
LAUNCH=1
LSREG=1
ARCHIVE_ONLY=0
SIMULATE_LAUNCH_FAILURE=0
SIMULATE_INTERRUPT=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dmg) DMG="$2"; SRC_APP=""; shift 2 ;;
    --app) SRC_APP="$2"; DMG=""; shift 2 ;;
    --target) TARGET="$2"; shift 2 ;;
    --search) SEARCH="$2"; shift 2 ;;
    --backups) BACKUPS="$2"; shift 2 ;;
    --report-dir) REPORT_DIR="$2"; shift 2 ;;
    --data-dir) DATA_DIR="$2"; shift 2 ;;
    --ipc-socket) IPC_SOCKET="$2"; shift 2 ;;
    --proc-scope) PROC_SCOPE="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --no-launch) LAUNCH=0; shift ;;
    --no-lsregister) LSREG=0; shift ;;
    --archive-backups-only) ARCHIVE_ONLY=1; shift ;;
    --simulate-launch-failure) SIMULATE_LAUNCH_FAILURE=1; shift ;;   # tests: exercise the rollback path
    --simulate-interrupt) SIMULATE_INTERRUPT=1; shift ;;             # tests: SIGINT right after the swap
    -h|--help) sed -n '2,35p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

real() { python3 -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }
TARGET="$(real "$TARGET")"                       # no trailing or double slashes, symlinks resolved
if [ -z "$SEARCH" ]; then
  # A test --target must never reach the real /Applications.
  if [ "$TARGET" = "/Applications" ]; then SEARCH="/Applications:$HOME/Applications"; else SEARCH="$TARGET"; fi
fi
[ -n "$IPC_SOCKET" ] || IPC_SOCKET="$DATA_DIR/IPC/nexus.sock"
[ -z "$PROC_SCOPE" ] || PROC_SCOPE="$(real "$PROC_SCOPE")"

INSTALLED="$TARGET/$APP_NAME"
STAGED="$TARGET/.NexusDownloadManager.app.installing"
PREVIOUS="$TARGET/.NexusDownloadManager.app.previous"
FAILED="$TARGET/.NexusDownloadManager.app.failed"
ARCHIVES="$BACKUPS/apps"
STAMP="$(date '+%Y%m%d-%H%M%S')"
REPORT_LINES=()
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nexus-install.XXXXXX")"
MOUNT=""
PHASE="checking"            # checking -> swapped -> verified | restored
OLD_BUILD=""
OLD_ARCHIVE=""
DB_SNAPSHOT=""
WAS_RUNNING=0

log()    { printf '%s\n' "$*"; REPORT_LINES+=("$*"); }
run()    { if [ "$DRY_RUN" = 1 ]; then log "  [dry-run] $*"; else "$@"; fi; }
die()    {
  log "FAILED: $*"
  # A failure after the swap puts the previous app back before exiting (once).
  if [ "$PHASE" = "swapped" ]; then restore_previous "$*" || true; fi
  write_report "FAILED"
  exit 1
}

write_report() {
  local status="$1"
  [ "$DRY_RUN" = 1 ] && return 0
  mkdir -p "$REPORT_DIR"
  local file="$REPORT_DIR/install-$STAMP.txt"
  { echo "Nexus install report — $STAMP — $status"; printf '%s\n' "${REPORT_LINES[@]}"; } > "$file"
  ln -sfn "$(basename "$file")" "$REPORT_DIR/latest.txt"
  echo "report: $file"
}

on_exit() {
  local rc=$?
  trap - EXIT INT TERM HUP
  # Any exit between the swap and a verified launch (set -e, a signal) restores the previous app.
  if [ "$PHASE" = "swapped" ]; then
    log "FAILED: the install stopped before the new build was verified (exit $rc)"
    restore_previous "interrupted" || true
    write_report "FAILED" || true
  fi
  if [ -n "$MOUNT" ]; then
    hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 || hdiutil detach "$MOUNT" -force -quiet >/dev/null 2>&1 || true
    # Never delete files under a volume that is still mounted.
    if mount | grep -qF " on $MOUNT "; then echo "warning: $MOUNT is still mounted; left $WORK in place" >&2; return; fi
  fi
  rm -rf "$WORK"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

pl()         { [ -f "$1/Contents/Info.plist" ] && "$PLISTBUDDY" -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }
bundle_id()  { pl "$1" CFBundleIdentifier; }
version_of() { pl "$1" CFBundleShortVersionString; }
build_of()   { pl "$1" CFBundleVersion; }
is_nexus()   { [ -d "$1" ] && [ ! -L "$1" ] && [ "$(bundle_id "$1")" = "$BUNDLE_ID" ]; }
# The code directory hash: covers the executable, Info.plist and the sealed resources.
code_id()    { { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p' | head -1 | cut -c1-12; } || true; }

# A full check of an app bundle: Nexus bundle id, version/build present, signature, arm64 binary.
verify_app() {
  local app="$1"
  is_nexus "$app" || { echo "not a Nexus app bundle: $app"; return 1; }
  [ -n "$(version_of "$app")" ] && [ -n "$(build_of "$app")" ] || { echo "no version/build in $app"; return 1; }
  [ -x "$app/Contents/MacOS/$EXE_NAME" ] || { echo "no executable in $app"; return 1; }
  codesign --verify --deep --strict "$app" 2>"$WORK/codesign.err" || { echo "signature check failed: $(head -1 "$WORK/codesign.err")"; return 1; }
  lipo -archs "$app/Contents/MacOS/$EXE_NAME" 2>/dev/null | grep -qw arm64 || { echo "no arm64 binary in $app"; return 1; }
  return 0
}

# ---- archives --------------------------------------------------------------------------------
# dist/backups/apps/NexusDownloadManager-<version>-build<N>-<code hash>.app.zip. An archive counts
# only if it extracts to a Nexus bundle that is identical, file by file, to the app it stands for.
# Every step is checked explicitly: callers use `archive_app … || die`, where set -e is off.
archive_name() {
  local id; id="$(code_id "$1")"
  echo "NexusDownloadManager-$(version_of "$1")-build$(build_of "$1")-${id:-unsigned}.app.zip"
}
same_content() { diff -rq --no-dereference "$1" "$2" >/dev/null 2>&1; }

archive_matches() {          # archive_matches ZIP APP
  local zip="$1" app="$2" dir inner
  dir="$(mktemp -d "$WORK/verify.XXXX")" || return 1
  /usr/bin/ditto -x -k "$zip" "$dir" 2>/dev/null || { rm -rf "$dir"; return 1; }
  # One top-level bundle; its folder name may differ from the app's (a backup named
  # NexusDownloadManager-1.0.0-build81.app holds the same bundle as NexusDownloadManager.app).
  inner="$(find "$dir" -mindepth 1 -maxdepth 1 -name '*.app' | head -1)"
  if [ "$(find "$dir" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" = 1 ] && [ -n "$inner" ] \
     && is_nexus "$inner" && same_content "$inner" "$app"; then rm -rf "$dir"; return 0; fi
  rm -rf "$dir"; return 1
}

archive_app() {
  local app="$1" zip name n=1
  name="$(archive_name "$app")" || return 1
  zip="$ARCHIVES/$name"
  while [ -e "$zip" ]; do
    if archive_matches "$zip" "$app"; then log "  archive exists and matches the app: ${zip#"$ROOT"/}"; OLD_ARCHIVE="$zip"; return 0; fi
    n=$((n + 1)); zip="$ARCHIVES/${name%.app.zip}-$n.app.zip"     # same name, different content: keep both
  done
  if [ "$DRY_RUN" = 1 ]; then log "  [dry-run] archive $app -> ${zip#"$ROOT"/}"; return 0; fi
  mkdir -p "$ARCHIVES" || return 1
  rm -f "$zip.partial"
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$zip.partial" || { rm -f "$zip.partial"; return 1; }
  archive_matches "$zip.partial" "$app" || { rm -f "$zip.partial"; log "  archive of $app did not match it"; return 1; }
  mv "$zip.partial" "$zip" || return 1
  [ -f "$zip" ] || return 1
  (cd "$ARCHIVES" && shasum -a 256 "$(basename "$zip")" > "$zip.sha256") || return 1
  [ -s "$zip.sha256" ] || return 1
  OLD_ARCHIVE="$zip"
  log "  archived and verified: ${zip#"$ROOT"/}"
}

# Remove one exact, confirmed Nexus bundle (never a pattern; never anything that isn't Nexus).
remove_bundle() {
  local app="$1" reason="$2"
  is_nexus "$app" || die "refusing to remove $app: not a Nexus app bundle"
  case "$(real "$app")" in
    /|/Applications|"$HOME"|"$HOME/Applications"|"$ROOT"|"$ROOT/dist"|"$(real "$BACKUPS")") die "refusing to remove $app" ;;
  esac
  if [ "$LSREG" = 1 ] && [ "$DRY_RUN" = 0 ]; then "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true; fi
  run rm -rf "$app"
  if [ "$DRY_RUN" = 0 ] && [ -e "$app" ]; then die "could not remove $app (check permissions); remove it by hand"; fi
  log "  $([ "$DRY_RUN" = 1 ] && echo "would remove" || echo "removed") ($reason): $app"
}

# ---- processes -------------------------------------------------------------------------------
# Running Nexus processes as "pid<TAB>app bundle path", from the kernel's executable path of each
# process (literal paths: no pattern matching, so names like "Nexus (1).app" or AppTranslocation
# copies are found too). With --proc-scope, only processes running from inside that folder.
nexus_procs() {
  python3 -I - "$EXE_NAME" "$PROC_SCOPE" <<'PY'
import ctypes, subprocess, sys
exe, scope = sys.argv[1], sys.argv[2]
lib = ctypes.CDLL("/usr/lib/libproc.dylib")
buf = ctypes.create_string_buffer(4096)
suffix = "/Contents/MacOS/" + exe
for tok in subprocess.run(["/bin/ps", "-axo", "pid="], capture_output=True, text=True).stdout.split():
    pid = int(tok)
    if lib.proc_pidpath(pid, buf, 4096) <= 0:
        continue
    path = buf.value.decode("utf-8", "replace")
    if path.endswith(suffix):
        app = path[: -len(suffix)]
        if not scope or app.startswith(scope.rstrip("/") + "/"):
            print(f"{pid}\t{app}")
PY
}
nexus_pids_at() {
  local want pid path; want="$(real "$1")"
  while IFS=$'\t' read -r pid path; do [ "$path" = "$want" ] && echo "$pid"; done < <(nexus_procs)
  return 0
}
alive() { kill -0 "$1" 2>/dev/null; }

# Asks one specific process to quit (a normal Quit, so downloads save their state) and waits.
quit_pid() {
  local pid="$1"
  osascript -l JavaScript -e 'ObjC.import("AppKit"); function run(a) {
      var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(Number(a[0]));
      if (app && !app.isNil()) { app.terminate; } }' "$pid" >/dev/null 2>&1 || true
  for _ in $(seq 1 120); do alive "$pid" || return 0; sleep 0.5; done
  return 1
}

# Quits every running Nexus (from any location) before anything is changed.
quit_all_nexus() {
  local pid app
  while IFS=$'\t' read -r pid app; do
    [ -n "$pid" ] || continue
    WAS_RUNNING=1
    log "  quitting Nexus (pid $pid) running from $app"
    [ "$DRY_RUN" = 1 ] && continue
    quit_pid "$pid" || die "Nexus (pid $pid, $app) did not quit within 60 s (an open dialog or a quit confirmation can block it); close it and run again. Nothing was changed."
  done < <(nexus_procs)
  return 0
}

# Stops the new build during a rollback: a normal quit first, then signals.
stop_pids_at() {
  local pid
  for pid in $(nexus_pids_at "$1"); do
    quit_pid "$pid" || { kill -TERM "$pid" 2>/dev/null || true; sleep 3; alive "$pid" && kill -KILL "$pid" 2>/dev/null; sleep 1; }
  done
  return 0
}

# ---- database snapshot -----------------------------------------------------------------------
# Taken while no Nexus runs, so the files are consistent. A rollback restores it only if the new
# build changed the database (an older build refuses a database a newer build migrated).
DB_FILES=(database.sqlite database.sqlite-wal database.sqlite-shm)
snapshot_db() {
  [ -f "$DATA_DIR/database.sqlite" ] || { log "  no database at $DATA_DIR (nothing to snapshot)"; return 0; }
  local dest="$DATA_DIR/Backups/pre-install-$STAMP" f
  if [ "$DRY_RUN" = 1 ]; then log "  [dry-run] snapshot the database to $dest"; return 0; fi
  mkdir -p "$dest" && chmod 700 "$dest" || die "could not create $dest; nothing was changed"
  for f in "${DB_FILES[@]}"; do
    if [ -f "$DATA_DIR/$f" ]; then cp -p "$DATA_DIR/$f" "$dest/$f" || die "could not snapshot $f; nothing was changed"; fi
  done
  DB_SNAPSHOT="$dest"
  log "  database snapshot: $dest"
}
db_changed() {
  local f
  for f in "${DB_FILES[@]}"; do
    if [ -f "$DB_SNAPSHOT/$f" ] || [ -f "$DATA_DIR/$f" ]; then
      cmp -s "$DB_SNAPSHOT/$f" "$DATA_DIR/$f" 2>/dev/null || return 0
    fi
  done
  return 1
}
restore_db() {
  [ -n "$DB_SNAPSHOT" ] && [ -d "$DB_SNAPSHOT" ] || return 0
  db_changed || { log "  database unchanged by the new build"; return 0; }
  local f
  for f in "${DB_FILES[@]}"; do rm -f "$DATA_DIR/$f"; done
  for f in "${DB_FILES[@]}"; do
    if [ -f "$DB_SNAPSHOT/$f" ]; then cp -p "$DB_SNAPSHOT/$f" "$DATA_DIR/$f" || { log "  could not restore $f; the snapshot stays at $DB_SNAPSHOT"; return 1; }; fi
  done
  log "  database restored from $DB_SNAPSHOT (the new build had changed it)"
}
# Keeps only this run's snapshot (the most recent pre-install state).
prune_db_snapshots() {
  [ -n "$DB_SNAPSHOT" ] || return 0
  local d
  for d in "$DATA_DIR"/Backups/pre-install-*; do
    [ -d "$d" ] && [ "$d" != "$DB_SNAPSHOT" ] && rm -rf "$d"
  done
  return 0
}

# ---- launch check ----------------------------------------------------------------------------
# The new process must run from the installed path, stay up for at least 5 s, and bring up its IPC
# socket (which comes after the download and torrent engines start) within 60 s.
launch_check() {
  local app="$1" started pid="" sock_ok=0
  started="$(date +%s)"
  if [ -n "$PROC_SCOPE" ]; then open -n -g "$app" || return 1; else open "$app" || return 1; fi
  for _ in $(seq 1 40); do pid="$(nexus_pids_at "$app" | head -1)"; [ -n "$pid" ] && break; sleep 0.5; done
  [ -n "$pid" ] || { echo "no process started from $app"; return 1; }
  for _ in $(seq 1 120); do
    alive "$pid" || { echo "it quit or crashed $(( $(date +%s) - started )) s after starting"; return 1; }
    if [ "$sock_ok" = 0 ] && [ -S "$IPC_SOCKET" ] && [ "$(stat -f %m "$IPC_SOCKET")" -ge "$started" ]; then sock_ok=1; fi
    if [ "$sock_ok" = 1 ] && [ $(( $(date +%s) - started )) -ge 5 ]; then
      echo "pid $pid, running from $app, up for $(( $(date +%s) - started )) s, IPC listening"; return 0
    fi
    sleep 0.5
  done
  echo "it started but its IPC socket did not come up within 60 s"; return 1
}

# ---- restore ---------------------------------------------------------------------------------
# Puts the previous app back (from the .previous copy, or else from its verified archive), restores
# the database if the new build changed it, relaunches it when Nexus was running or a launch check
# was requested, and checks that it runs. Runs at most once.
restore_previous() {
  local why="$1" result
  [ "$PHASE" = "swapped" ] || return 0
  PHASE="restoring"
  log "rolling back: $why"
  stop_pids_at "$INSTALLED"
  if [ -e "$FAILED" ]; then is_nexus "$FAILED" && rm -rf "$FAILED"; fi
  if [ -e "$PREVIOUS" ] && is_nexus "$PREVIOUS"; then
    if [ -e "$INSTALLED" ]; then mv "$INSTALLED" "$FAILED" || { log "  could not move the new build aside; the previous build is at $PREVIOUS"; PHASE="restored"; return 1; }; fi
    mv "$PREVIOUS" "$INSTALLED" || { log "  could not restore $PREVIOUS"; PHASE="restored"; return 1; }
  elif [ -n "$OLD_ARCHIVE" ] && [ -f "$OLD_ARCHIVE" ]; then
    log "  $PREVIOUS is missing; restoring from $OLD_ARCHIVE"
    rm -rf "$STAGED.restore"; mkdir -p "$STAGED.restore"
    /usr/bin/ditto -x -k "$OLD_ARCHIVE" "$STAGED.restore" && is_nexus "$STAGED.restore/$APP_NAME" || { log "  the archive did not extract; restore it by hand: $OLD_ARCHIVE"; PHASE="restored"; return 1; }
    if [ -e "$INSTALLED" ]; then mv "$INSTALLED" "$FAILED" || true; fi
    mv "$STAGED.restore/$APP_NAME" "$INSTALLED" && rm -rf "$STAGED.restore"
  elif [ -z "$OLD_BUILD" ]; then
    log "  nothing was installed before this run; removing the new build"
    if [ -e "$INSTALLED" ]; then mv "$INSTALLED" "$FAILED" || true; fi
  fi
  if [ -e "$FAILED" ] && is_nexus "$FAILED"; then "$LSREGISTER" -u "$FAILED" >/dev/null 2>&1 || true; rm -rf "$FAILED"; fi
  restore_db || true
  PHASE="restored"
  if [ -n "$OLD_BUILD" ]; then
    log "  previous build $OLD_BUILD is back at $INSTALLED (build now reads $(build_of "$INSTALLED"))"
    if [ "$WAS_RUNNING" = 1 ] || [ "$LAUNCH" = 1 ]; then
      if result="$(launch_check "$INSTALLED")"; then log "  previous build relaunched and verified: $result"
      else log "  WARNING: the restored build did not pass its launch check: $result"; fi
    fi
  fi
  return 0
}

# ---- other copies, backups, Launch Services --------------------------------------------------
# Converts every .app backup in dist/backups into a verified .zip, then removes the .app copy so
# macOS can neither launch it nor send nexusdm:// links to it. Idempotent.
archive_app_backups() {
  log "Backups: .app bundles in ${BACKUPS#"$ROOT"/} become verified .zip archives in ${ARCHIVES#"$ROOT"/}"
  local n=0 app
  shopt -s nullglob
  for app in "$BACKUPS"/*.app; do
    is_nexus "$app" || { log "  skipped (not a Nexus app): $app"; continue; }
    archive_app "$app" || die "could not archive $app; it was kept"
    remove_bundle "$app" "archived backup"
    n=$((n + 1))
  done
  shopt -u nullglob
  log "  .app backups converted: $n"
}

# Every bundle path Launch Services has registered with the Nexus bundle id (whatever its name).
ls_nexus_paths() {
  "$LSREGISTER" -dump 2>/dev/null | awk -v id="$BUNDLE_ID" '
    /^-{20,}/ { p = ""; next }
    /^path:/ { p = $0; sub(/^path:[ \t]*/, "", p); sub(/ \(0x[0-9a-f]+\)$/, "", p); next }
    /^identifier:/ { v = $0; sub(/^identifier:[ \t]*/, "", v); if (v == id && p ~ /\.app$/) print p; p = "" }
  ' | sort -u
}

# Unregisters every Nexus copy Launch Services knows except the installed one.
unregister_others() {
  [ "$LSREG" = 1 ] || return 0
  local keep path count=0
  keep="$(real "$INSTALLED")"
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    [ "$(real "$path" 2>/dev/null || echo "$path")" = "$keep" ] && continue
    run "$LSREGISTER" -u "$path" >/dev/null 2>&1 || true
    count=$((count + 1))
  done < <(ls_nexus_paths)
  [ "$DRY_RUN" = 1 ] || "$LSREGISTER" -f "$INSTALLED" >/dev/null 2>&1 || true
  log "Launch Services: $count other Nexus registration(s) $([ "$DRY_RUN" = 1 ] && echo "would be" || echo "were") removed; registered: $INSTALLED"
}

installed_copies() {
  local dir app IFS=:
  for dir in $SEARCH; do
    [ -d "$dir" ] || continue
    while IFS= read -r app; do
      if is_nexus "$app"; then real "$app"; fi   # an if, not &&: a non-Nexus app must not fail the pipeline
    done < <(find "$dir" -maxdepth 2 -name "*.app" -type d -prune 2>/dev/null)
  done | sort -u
}

# 0. An earlier run that was killed (kill -9, power loss) can leave the hidden working copies.
recover_leftovers() {
  if [ -e "$STAGED" ]; then
    is_nexus "$STAGED" || die "$STAGED is not a Nexus app; not touching it"
    log "  removing an unfinished copy from an earlier run: $STAGED"
    run rm -rf "$STAGED"
  fi
  if [ -e "$FAILED" ]; then
    is_nexus "$FAILED" || die "$FAILED is not a Nexus app; not touching it"
    log "  removing a rolled-back build from an earlier run: $FAILED"
    run rm -rf "$FAILED"
  fi
  if [ -e "$PREVIOUS" ]; then
    is_nexus "$PREVIOUS" || die "$PREVIOUS is not a Nexus app; not touching it"
    # An earlier run stopped between the swap and a verified launch: the .previous copy is the
    # last known-good build, so it goes back in place before anything else happens.
    log "  an earlier install did not finish: putting back the last known-good build $(build_of "$PREVIOUS")"
    if [ "$DRY_RUN" = 1 ]; then log "  [dry-run] restore $PREVIOUS -> $INSTALLED"; return 0; fi
    quit_all_nexus
    if [ -e "$INSTALLED" ]; then
      is_nexus "$INSTALLED" || die "$INSTALLED exists but is not a Nexus app; not touching it"
      archive_app "$INSTALLED" || die "could not archive the unverified build at $INSTALLED; nothing was changed"
      mv "$INSTALLED" "$FAILED" || die "could not move $INSTALLED aside"
    fi
    mv "$PREVIOUS" "$INSTALLED" || die "could not restore $PREVIOUS"
    if [ -e "$FAILED" ]; then rm -rf "$FAILED"; fi
    log "  restored build $(build_of "$INSTALLED") at $INSTALLED"
  fi
  return 0
}

# ---------------------------------------------------------------------------------------------

log "Nexus install — $STAMP$([ "$DRY_RUN" = 1 ] && echo ' (dry run: nothing is changed)')"
log "target: $INSTALLED; other locations checked: $SEARCH"

if [ "$ARCHIVE_ONLY" = 1 ]; then
  archive_app_backups
  unregister_others
  write_report "OK"; exit 0
fi

recover_leftovers

# 1. The artifact.
if [ -n "$DMG" ]; then
  [ -f "$DMG" ] || die "no DMG at $DMG"
  SUMS="$(dirname "$DMG")/SHA256SUMS.txt"
  [ -f "$SUMS" ] || die "no SHA256SUMS.txt next to $DMG"
  expected="$(awk -v f="$(basename "$DMG")" '$2 == f {print $1}' "$SUMS")"
  actual="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
  [ -n "$expected" ] && [ "$expected" = "$actual" ] || die "DMG checksum mismatch (expected ${expected:-none}, got $actual)"
  log "DMG: $DMG"
  log "  SHA-256 $actual (matches SHA256SUMS.txt)"
  MOUNT="$WORK/mnt"
  mkdir -p "$MOUNT"
  hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" "$DMG" -quiet || { MOUNT=""; die "the DMG did not mount"; }
  SRC_APP="$MOUNT/$APP_NAME"
fi
[ -n "$SRC_APP" ] && [ -d "$SRC_APP" ] || die "no app to install"
why="$(verify_app "$SRC_APP")" || die "the new app failed verification: $why"
# A quarantined app would run translocated or wait behind a Gatekeeper prompt. The script never
# removes the quarantine flag (that is the user's decision); it stops before changing anything.
if xattr "$SRC_APP" 2>/dev/null | grep -qx 'com.apple.quarantine'; then
  die "the new app is quarantined (downloaded file): macOS asks the user to approve it first. Nothing was changed."
fi
NEW_VERSION="$(version_of "$SRC_APP")"; NEW_BUILD="$(build_of "$SRC_APP")"
log "new app: version $NEW_VERSION, build $NEW_BUILD; bundle id, signature and arm64 verified"

# 2. Archive what is installed now (the rollback copy).
if [ -e "$INSTALLED" ]; then
  is_nexus "$INSTALLED" || die "$INSTALLED exists but is not a Nexus app; not touching it"
  OLD_BUILD="$(build_of "$INSTALLED")"
  log "installed now: version $(version_of "$INSTALLED"), build $OLD_BUILD"
  archive_app "$INSTALLED" || die "could not archive the installed app; nothing was changed"
fi

if [ -e "$INSTALLED" ] && same_content "$SRC_APP" "$INSTALLED"; then
  log "build $NEW_BUILD is already installed and identical; no reinstall"
  IDENTICAL=1
else
  IDENTICAL=0
  # 3. Quit every running Nexus, snapshot the database.
  log "Quit Nexus and snapshot the database:"
  quit_all_nexus
  snapshot_db
  # 4. Stage and swap.
  if [ "$DRY_RUN" = 1 ]; then
    log "  [dry-run] copy new app to $STAGED, verify it, swap it into $INSTALLED"
  else
    /usr/bin/ditto "$SRC_APP" "$STAGED" || { rm -rf "$STAGED"; die "could not copy the new app to $TARGET (disk full?); nothing was changed"; }
    why="$(verify_app "$STAGED")" || { rm -rf "$STAGED"; die "the copied app failed verification: $why; nothing was changed"; }
    if [ -e "$INSTALLED" ]; then
      mv "$INSTALLED" "$PREVIOUS" || { rm -rf "$STAGED"; die "could not move the installed app aside; nothing was changed"; }
    fi
    PHASE="swapped"     # from here on, any failure or interruption restores the previous app
    mv "$STAGED" "$INSTALLED" || die "could not move the new app into place"
    log "installed: $INSTALLED (build $(build_of "$INSTALLED"))"
    [ "$SIMULATE_INTERRUPT" = 0 ] || kill -INT $$
    # 5. Verify, or roll back.
    [ "$(build_of "$INSTALLED")" = "$NEW_BUILD" ] || die "installed build reads $(build_of "$INSTALLED")"
    [ "$SIMULATE_LAUNCH_FAILURE" = 0 ] || die "simulated launch failure (test)"
    if [ "$LAUNCH" = 1 ]; then
      result="$(launch_check "$INSTALLED")" || die "the new build did not pass its launch check: $result"
      log "launch verified: $result"
    else
      log "launch check skipped (--no-launch)"
    fi
    PHASE="verified"
    prune_db_snapshots
    # The new build works: the previous one is archived (step 2), so its working copy can go.
    if [ -e "$PREVIOUS" ]; then remove_bundle "$PREVIOUS" "replaced by build $NEW_BUILD"; fi
  fi
fi

# 6. Other installed copies (each confirmed and archived first). Each one running is asked to quit
# by its own process id, so the installed app is never the one that gets quit.
log "Other installed Nexus copies:"
others=0
while IFS= read -r app; do
  [ -n "$app" ] || continue
  [ "$app" = "$(real "$INSTALLED")" ] && continue
  for pid in $(nexus_pids_at "$app"); do
    WAS_RUNNING=1
    log "  quitting the copy at $app (pid $pid)"
    [ "$DRY_RUN" = 1 ] || quit_pid "$pid" || die "the copy at $app (pid $pid) did not quit; it was kept"
  done
  archive_app "$app" || die "could not archive $app; it was kept"
  remove_bundle "$app" "older or duplicate installed copy (build $(build_of "$app"))"
  others=$((others + 1))
done < <(installed_copies)
log "  removed: $others"

# The identical-build shortcut skipped the launch check: make sure the installed app runs when a
# Nexus was running before (or a launch check is wanted) and it isn't running now.
if [ "$DRY_RUN" = 0 ] && [ "$IDENTICAL" = 1 ] && [ "$LAUNCH" = 1 ] && [ -z "$(nexus_pids_at "$INSTALLED")" ]; then
  result="$(launch_check "$INSTALLED")" || die "the installed build did not pass its launch check: $result"
  log "launch verified: $result"
fi

# 7. Backups as archives; Launch Services knows only the installed app.
archive_app_backups
unregister_others

# 8. Exactly one.
if [ "$DRY_RUN" = 0 ]; then
  remaining="$(installed_copies)"
  count="$(printf '%s\n' "$remaining" | grep -c . || true)"
  [ "$count" = 1 ] || die "expected exactly one installed Nexus app, found $count: $remaining"
  [ "$(build_of "$INSTALLED")" = "$NEW_BUILD" ] || die "installed build is $(build_of "$INSTALLED"), expected $NEW_BUILD"
  log "RESULT: exactly one Nexus app installed: $INSTALLED — version $NEW_VERSION, build $NEW_BUILD"
fi
write_report "OK"
