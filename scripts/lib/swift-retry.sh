#!/usr/bin/env bash
# Runs a swift command, retrying (up to 4 attempts) only when the build fails with the known
# intermittent Swift Testing macro-plugin error of the SwiftPM "swiftbuild" backend:
#   "external macro implementation type 'TestingMacros…' could not be found"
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
