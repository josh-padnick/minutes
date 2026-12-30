#!/bin/sh
# Builds build/minutes-voices, which tells voices apart: the one part of the helper with a dependency, FluidAudio.
#
# It is fetched at one exact commit, which git verifies, and compiled here. As a Swift package it would bring 600 MB
# of history and a prebuilt library that Minutes has no use for. It takes a minute, once, until the commit or the
# compiler changes.
set -eu
cd "$(dirname "$0")/../.."
commit=7e73ea3099706a21cf06e478c4440d1e9cdd0830 # v0.18.8
target=arm64-apple-macos26.0
lib=build/voices
source=$lib/FluidAudio/Sources
include="-I $source/FastClusterWrapper/include -I $source/MachTaskSelfWrapper/include"

built="$commit $(swiftc --version 2>/dev/null | head -1)"
if [ "$(cat $lib/built 2>/dev/null)" != "$built" ]; then
  echo "Getting and building FluidAudio, which tells voices apart. This takes a minute, once."
  rm -rf build/voices
  git init --quiet $lib/FluidAudio
  git -C $lib/FluidAudio fetch --quiet --depth 1 https://github.com/FluidInference/FluidAudio $commit || {
    echo "Could not get FluidAudio from GitHub." >&2
    exit 1
  }
  git -C $lib/FluidAudio -c advice.detachedHead=false checkout --quiet $commit
  clang++ -O2 -std=c++17 -target $target -w $include -c $source/FastClusterWrapper/FastClusterWrapper.cpp -o $lib/FastCluster.o
  clang -O2 -target $target $include -c $source/MachTaskSelfWrapper/MachTaskSelf.c -o $lib/MachTaskSelf.o
  # The flags are its Package.swift's, without text to speech.
  swiftc -O -wmo -num-threads 8 -suppress-warnings -swift-version 6 -target $target -D Diarizer -parse-as-library \
    -module-name FluidAudio -package-name FluidAudio -emit-module -emit-library -static -o $lib/libFluidAudio.a \
    $include $(find $source/FluidAudio -name '*.swift')
  echo "$built" > $lib/built
fi
swiftc -O -swift-version 5 -target $target -o build/minutes-voices -I $lib $include -L $lib -lFluidAudio \
  $lib/FastCluster.o $lib/MachTaskSelf.o -lc++ -Xlinker -dead_strip helper/Capture.swift helper/Protocol.swift helper/voices/*.swift
