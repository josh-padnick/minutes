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
new=build/new/Minutes.app

mkdir -p build
swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -o build/minutes-helper helper/*.swift
helper/voices/build.sh
blood build minutes.main -o build/minutes
if [ ! -f build/Minutes.icns ] || [ resources/icon.swift -nt build/Minutes.icns ]; then
  swift resources/icon.swift build/Minutes.iconset
  iconutil -c icns -o build/Minutes.icns build/Minutes.iconset
fi

rm -rf "$new"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources"
cp resources/Info.plist "$new/Contents/Info.plist"
# So the app can tell whether there is a newer version, and where to build it.
if commit=$(git rev-parse HEAD 2>/dev/null); then
  /usr/libexec/PlistBuddy -c "Add :MinutesCommit string $commit" -c "Add :MinutesSource string $PWD" "$new/Contents/Info.plist"
fi
cp build/Minutes.icns "$new/Contents/Resources/"
cp -R resources/extension "$new/Contents/Resources/"
# FluidAudio is part of minutes-voices, and what it is made of asks to be named.
mkdir -p "$new/Contents/Resources/Licenses"
for name in LICENSE ThirdPartyLicenses/fastcluster-LICENSE.md ThirdPartyLicenses/vbx-LICENSE.md; do
  cp "build/voices/FluidAudio/$name" "$new/Contents/Resources/Licenses/FluidAudio-$(basename "$name")"
done
cp build/minutes build/minutes-helper build/minutes-voices "$new/Contents/MacOS/"
identity="${MINUTES_SIGN_IDENTITY:-}"
if [ -z "$identity" ]; then
  identity="Minutes Local Signing"
  security find-certificate -c "$identity" >/dev/null 2>&1 || identity="-"
fi
# The helper carries the app's own identifier: macOS tells anyone else that notifications were never allowed.
codesign --force --sign "$identity" --identifier com.joshpadnick.minutes "$new/Contents/MacOS/minutes-helper"
codesign --force --sign "$identity" "$new/Contents/MacOS/minutes-voices"
codesign --force --sign "$identity" "$new"
codesign --verify --strict "$new"
# Only a finished app takes the old one's place. Replacing the app under a recording would cost its last steps.
if pgrep -f "Minutes.app/Contents/MacOS/minutes-helper record " >/dev/null; then
  echo "Minutes is recording. Stop the recording, then build again." >&2
  exit 3
fi
rm -rf "$app"
mv "$new" "$app"
echo "Built $PWD/$app"

if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Minutes.app
  cp -R "$app" /Applications/
  echo "Installed /Applications/Minutes.app"
fi
