#!/bin/sh
# Runs every check: the Blood tests, and the Swift helper's own.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.blood/bin:$PATH"
mkdir -p build
swiftc -swift-version 5 -target arm64-apple-macos26.0 -o build/helper-tests helper/CallWindow.swift helper/Capture.swift helper/Names.swift \
  helper/Protocol.swift helper/voices/Voice.swift helper/tests/main.swift
build/helper-tests
blood check
blood test
