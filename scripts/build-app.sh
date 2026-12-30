#!/bin/sh
# Builds build/Minutes.app. Pass --install to copy it to /Applications.
#
# Signs with the certificate from scripts/make-cert.sh when there is one, so macOS keeps the app's permissions
# between builds. Without it the app is signed ad hoc, and macOS asks again after each rebuild. Set
# MINUTES_SIGN_IDENTITY to use another certificate.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.blood/bin:$PATH"
app=build/Minutes.app

mkdir -p build
swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -o build/minutes-helper helper/*.swift
blood build minutes.main -o build/minutes
if [ ! -f build/Minutes.icns ] || [ resources/icon.swift -nt build/Minutes.icns ]; then
  swift resources/icon.swift build/Minutes.iconset
  iconutil -c icns -o build/Minutes.icns build/Minutes.iconset
fi

# Replacing the app under a recording would cost its last steps.
if pgrep -f "$PWD/$app/Contents/MacOS/minutes-helper record " >/dev/null; then
  echo "Minutes is recording. Stop the recording, then build again." >&2
  exit 1
fi
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp resources/Info.plist "$app/Contents/Info.plist"
cp build/Minutes.icns "$app/Contents/Resources/"
cp -R resources/extension "$app/Contents/Resources/"
cp build/minutes build/minutes-helper "$app/Contents/MacOS/"
identity="${MINUTES_SIGN_IDENTITY:-}"
if [ -z "$identity" ]; then
  identity="Minutes Local Signing"
  security find-certificate -c "$identity" >/dev/null 2>&1 || identity="-"
fi
# The helper carries the app's own identifier: macOS tells anyone else that notifications were never allowed.
codesign --force --sign "$identity" --identifier com.joshpadnick.minutes "$app/Contents/MacOS/minutes-helper"
codesign --force --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"

if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Minutes.app
  cp -R "$app" /Applications/
  echo "Installed /Applications/Minutes.app"
fi
