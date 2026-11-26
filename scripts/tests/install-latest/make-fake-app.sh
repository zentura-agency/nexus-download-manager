#!/bin/bash
set -e
BIN="$NEXUS_FAKE_BIN"; dir="$1"; build="$2"; mode="$3"; sock="$4"; data="$5"
app="$dir"; rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$BIN" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.nexusdm.NexusDownloadManager</string>
<key>CFBundleExecutable</key><string>NexusDownloadManager</string><key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>CFBundleVersion</key><string>$build</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
P
echo "$mode" > "$app/Contents/Resources/mode"; echo "$sock" > "$app/Contents/Resources/socket"; echo "$data" > "$app/Contents/Resources/datadir"; echo "$build" > "$app/Contents/Resources/build"
codesign -s - --force "$app" >/dev/null 2>&1
