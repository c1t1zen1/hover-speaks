#!/bin/bash
# Text edits, moved cursors and undo in real Mac apps, on a real screen (no key, no network).
# It opens apps, clicks and types, so it runs only on a CI Mac.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ "${CI:-}" = true ] || { echo "Only on CI: it takes over the screen."; exit 1; }
LIB=$(scripts/compile.sh debug | tail -1)
mkdir -p build/Editing .build/editing
swiftc -sdk "${HOVER_SDK:-$(xcrun --show-sdk-path)}" -swift-version 5 -target arm64-apple-macos14.0 -Onone -module-name EditingTest \
  -I "$LIB/mods" -L "$LIB" -lDiveKit -o .build/editing/test Tests/Editing/main.swift
.build/editing/test "$(pwd)/build/Editing"
