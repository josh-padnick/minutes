#!/bin/sh
# Makes the sample meeting: ten minutes of invented conversation with audio, video, a transcript and notes.
#
#   dev/sample/make.sh OUT_DIR                 writes OUT_DIR/meetings/<id>/, replacing the last one made there
#   dev/sample/make.sh OUT_DIR --write-notes   has Claude write the notes again first, and keeps them in notes.json
#
# Open it with MINUTES_HOME=OUT_DIR. The words are in conversation.txt. It takes about two minutes and plays no sound.
set -eu
[ $# -ge 1 ] || { sed -n '2,7p' "$0" >&2; exit 2; }
mkdir -p "$1"
out=$(cd "$1" && pwd)
cd "$(dirname "$0")"
PATH="$HOME/.blood/bin:$PATH"
work=$(mktemp -d "${TMPDIR:-/tmp}/sample.XXXXXX")
trap 'rm -rf "$work"' EXIT

echo "Speaking"
swift speak.swift conversation.txt "$work/home" "$work/timeline.json"
meeting=$(echo "$work"/home/meetings/*)

echo "Drawing"
swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -o "$work/video" video/*.swift
"$work/video" "$work/timeline.json" "$meeting/audio.m4a" "$meeting/video.mp4"

if [ "${2:-}" = "--write-notes" ]; then
  echo "Writing notes"
  swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -o "$work/helper" ../../helper/*.swift
  (cd ../.. && blood build minutes.gallery.notes_tool -o "$work/notes-tool")
  MINUTES_HOME="$work/home" MINUTES_HELPER="$work/helper" MINUTES_ENGINE=claude "$work/notes-tool"
  swift notes.swift save "$meeting/meeting.json" notes.json
else
  swift notes.swift put notes.json "$meeting/meeting.json"
fi

mkdir -p "$out/meetings"
rm -rf "$out/meetings/$(basename "$meeting")"
cp -R "$meeting" "$out/meetings/"
echo "Made $out/meetings/$(basename "$meeting")"
