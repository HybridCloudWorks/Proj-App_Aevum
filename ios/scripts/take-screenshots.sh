#!/usr/bin/env bash
# Opens the debug build on made-up data and photographs each screen, so a
# change can be looked at without a Mac.
#
# Usage: take-screenshots.sh <derived data folder> <output folder>
# Needs SIMULATOR_UDID, a booted simulator. DISPLAYS lists the displays to
# photograph on a device with more than one: "1 3" is the outer and the inner
# display of an iPhone Duo, and the one that is off comes out black.
set -euo pipefail

derived="${1:?usage: take-screenshots.sh <derived data> <output>}"
output="${2:?usage: take-screenshots.sh <derived data> <output>}"
device="${SIMULATOR_UDID:?SIMULATOR_UDID is not set}"
bundle="app.aevum.aevumNative"
mkdir -p "$output"

app="$(find "$derived/Build/Products" -maxdepth 2 -name Aevum.app | head -1)"
xcrun simctl install "$device" "$app"

# Not every kind of simulator has a status bar or an appearance to set.
setting() { xcrun simctl "$@" 2>/dev/null || echo "Not available here: simctl $1"; }
setting status_bar "$device" override --time "9:41" --batteryState charged --batteryLevel 100

shoot() {
  local name="$1"
  shift
  xcrun simctl terminate "$device" "$bundle" 2>/dev/null || true
  xcrun simctl launch "$device" "$bundle" -demo "$@"
  # A slow Mac can still be animating the first screen after six seconds.
  sleep 10
  if [ -z "${DISPLAYS:-}" ]; then
    xcrun simctl io "$device" screenshot "$output/$name.png"
  else
    for display in $DISPLAYS; do
      xcrun simctl io "$device" screenshot --display="$display" "$output/$name-display$display.png"
    done
  fi
}

setting ui "$device" appearance light
shoot 1-sign-in -demo-signed-out
shoot 2-welcome -demo-new
shoot 3-photos -demo-screen photos
shoot 4-tree -demo-screen tree
shoot 5-person -demo-screen person
shoot 6-photo -demo-screen photo
shoot 7-sharing -demo-screen sharing
shoot 11-export -demo-screen export
setting ui "$device" appearance dark
shoot 8-tree-dark -demo-screen tree
setting ui "$device" content_size accessibility-large
shoot 9-tree-large-text -demo-screen tree
setting ui "$device" content_size large
setting ui "$device" appearance light
