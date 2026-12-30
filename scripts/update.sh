#!/bin/sh
# Brings the source up to date with GitHub and builds the app again. Minutes runs this when you press Update.
# Pass --install to put the result in /Applications too. What goes wrong is said on the last line, in plain words.
set -eu
cd "$(dirname "$0")/.."
stop() { echo "$1" >&2; exit 1; }
[ "$(git branch --show-current)" = main ] || stop "The source folder is on another branch. Switch it to main, then try again."
[ -z "$(git status --porcelain)" ] || stop "The source folder has changes that are not committed. Commit or undo them, then try again."
git pull --quiet --ff-only origin main || stop "Could not get the new version from GitHub."
scripts/build-app.sh "$@" || {
  # 3 has said what is wrong already.
  [ $? = 3 ] && exit 1
  stop "The new version could not be built, so nothing was replaced."
}
