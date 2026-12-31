#!/bin/bash
# Builds a test copy of Kumo that checks itself, using separate data. Takes about a minute.
cd "$(dirname "$0")/.." || exit 1
OUT="$PWD/tests/results"; APP="$PWD/build.noindex/KumoTest.app"
mkdir -p "$OUT" "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "Building the test copy..."
xcrun swiftc -O -swift-version 5 -parse-as-library -D SELFTEST -target "$(uname -m)-apple-macos12.0" src/Kumo.swift -o "$APP/Contents/MacOS/Kumo" > "$OUT/log.txt" 2>&1 || { cat "$OUT/log.txt"; echo "BUILD FAILED" | tee -a "$OUT/log.txt"; exit 1; }
sed 's/local.kumo.desktopbuddy/local.kumo.selftest/' src/Info.plist > "$APP/Contents/Info.plist"
cp art/*.png src/parser.js src/Kumo.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP" >> "$OUT/log.txt" 2>&1
echo "main app running: $(pgrep -x Kumo | wc -l)" >> "$OUT/log.txt"
KUMO_OUT="$OUT" "$APP/Contents/MacOS/Kumo" 2>&1 | tee -a "$OUT/log.txt"
rm -rf build.noindex
