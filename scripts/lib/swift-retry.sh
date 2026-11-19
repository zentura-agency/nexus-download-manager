#!/usr/bin/env bash
# Runs a swift command, retrying (up to 4 attempts) only when the build fails with the known
# intermittent Swift Testing macro-plugin error of the SwiftPM "swiftbuild" backend:
#   "… plugin for module 'TestingMacros' not found"
# Any other failure is returned immediately.
swift_retry() {
  local attempt out rc
  for attempt in 1 2 3 4; do
    out="$("$@" 2>&1)"; rc=$?
    if [ $rc -eq 0 ] || ! grep -q "plugin for module 'TestingMacros' not found" <<<"$out"; then
      printf '%s\n' "$out"
      return $rc
    fi
    echo "[swift-retry] TestingMacros plugin glitch, retrying ($attempt/4)" >&2
  done
  printf '%s\n' "$out"
  return $rc
}

# The swiftbuild backend sometimes leaves debug executables built by `swift build --build-tests`
# without the linker's ad-hoc signature (observed for nexus-native-host). Apple silicon kills
# unsigned binaries at launch, so the end-to-end tests that spawn them fail with SIGKILL.
# Re-apply the same local ad-hoc signature the linker normally writes. Test binaries only;
# shipped binaries are signed by build-app.sh.
ensure_test_executables_signed() {
  local dir exe
  dir="$(swift build --show-bin-path 2>/dev/null)" || return 0
  for exe in "$dir/nexus-native-host" "$dir/NexusDownloadManager" "$dir/nexus-bench"; do
    [ -x "$exe" ] || continue
    if ! codesign -v "$exe" >/dev/null 2>&1; then
      echo "note: re-signing unsigned test executable $(basename "$exe") (toolchain quirk)" >&2
      codesign -s - -f "$exe" >/dev/null 2>&1 || return 1
    fi
  done
  return 0
}
