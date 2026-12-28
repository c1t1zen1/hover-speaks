#!/bin/bash
# Hover works in front with the real mouse and keys, in real Mac apps, with scripted answers in place of Holo's (no key, no network).
# It moves the pointer, so it runs only on a CI Mac. SOURCES: another checkout's Sources/DiveKit, to compare with.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ "${CI:-}" = true ] || { echo "Only on CI: it takes over the mouse."; exit 1; }
OUT=${OUT:-build/Control}; BUILD=${OUT/build/.build}; mkdir -p "$OUT" "$BUILD"
FLAGS=(-sdk "$(xcrun --show-sdk-path)" -swift-version 5 -target "$(uname -m)-apple-macos14.0" -Onone -enable-testing -suppress-warnings)
swiftc "${FLAGS[@]}" -module-name DiveKit -parse-as-library -emit-module -emit-module-path "$BUILD/DiveKit.swiftmodule" \
  -emit-library -static -o "$BUILD/libDiveKit.a" $(find "${SOURCES:-Sources/DiveKit}" -name '*.swift')
swiftc "${FLAGS[@]}" -module-name ControlTest -I "$BUILD" -L "$BUILD" -lDiveKit -o "$BUILD/test" Tests/Control/main.swift Tests/Background/Script.swift
status=0
"$BUILD/test" "$OUT" -baseURL http://127.0.0.1:18244/v1 -logLevel debug || status=1
# "Work in the Background" was on when Hover was last quit: the next start has the mouse all the same.
"$BUILD/test" "$OUT/left-on" -baseURL http://127.0.0.1:18244/v1 -logLevel debug -background YES || status=1
exit $status
