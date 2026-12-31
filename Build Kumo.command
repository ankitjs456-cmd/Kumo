#!/bin/bash
# Run me with bash, or double-click me. I build Kumo.app, put it in the Applications folder inside your home folder, and open it.
cd "$(dirname "$0")" || exit 1
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Your Mac needs Apple's free Command Line Tools first."
  echo "Click Install in the window that opens. When it finishes, run this file again."
  xcode-select --install
  exit 1
fi
echo "Building Kumo. This takes up to a minute..."
APP="build.noindex/Kumo.app"
rm -rf build.noindex
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN="$APP/Contents/MacOS/Kumo"
for A in "$(uname -m)"; do
  xcrun swiftc -O -swift-version 5 -parse-as-library -target "$A-apple-macos12.0" src/Kumo.swift -o "build.noindex/Kumo-$A" 2> "build-log-$A.txt" && rm -f "build-log-$A.txt"
done
if [ ! -f "build.noindex/Kumo-$(uname -m)" ]; then
  echo; cat "build-log-$(uname -m).txt"; echo
  echo "The build didn't work. Tell Claude: the details are in the build-log file."
  exit 1
fi
xcrun lipo -create build.noindex/Kumo-* -output "$BIN" || cp "build.noindex/Kumo-$(uname -m)" "$BIN"
cp src/Info.plist "$APP/Contents/Info.plist"
cp art/*.png src/parser.js src/Kumo.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP" 2> build-log.txt || { echo "Signing failed. See build-log.txt."; exit 1; }
pkill -x Kumo 2>/dev/null; sleep 1
mkdir -p "$HOME/Applications" && rm -rf "$HOME/Applications/Kumo.app" && mv "$APP" "$HOME/Applications/Kumo.app" && rm -rf build.noindex
open "$HOME/Applications/Kumo.app" && echo "Done. Kumo is on your screen. Look for the paw in your menu bar."
