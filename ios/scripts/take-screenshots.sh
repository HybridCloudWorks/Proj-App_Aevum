#!/usr/bin/env bash
# Opens the debug build on made-up data and photographs each screen, so a
# change can be looked at without a Mac.
#
# Usage: take-screenshots.sh <derived data folder> <output folder>
# Needs SIMULATOR_UDID, a booted simulator.
set -euo pipefail

derived="${1:?usage: take-screenshots.sh <derived data> <output>}"
output="${2:?usage: take-screenshots.sh <derived data> <output>}"
device="${SIMULATOR_UDID:?SIMULATOR_UDID is not set}"
bundle="app.aevum.aevumNative"
mkdir -p "$output"

xcrun simctl install "$device" "$derived/Build/Products/Debug-iphonesimulator/Aevum.app"
xcrun simctl status_bar "$device" override --time "9:41" --batteryState charged --batteryLevel 100

shoot() {
  local name="$1"
  shift
  xcrun simctl terminate "$device" "$bundle" 2>/dev/null || true
  xcrun simctl launch "$device" "$bundle" -demo "$@"
  sleep 6
  xcrun simctl io "$device" screenshot "$output/$name.png"
}

xcrun simctl ui "$device" appearance light
shoot 1-sign-in -demo-signed-out
shoot 2-welcome -demo-new
shoot 3-photos -demo-screen photos
shoot 4-tree -demo-screen tree
shoot 5-person -demo-screen person
shoot 6-photo -demo-screen photo
shoot 7-sharing -demo-screen sharing
xcrun simctl ui "$device" appearance dark
shoot 8-tree-dark -demo-screen tree
xcrun simctl ui "$device" content_size accessibility-large
shoot 9-tree-large-text -demo-screen tree
xcrun simctl ui "$device" content_size large
xcrun simctl ui "$device" appearance light
