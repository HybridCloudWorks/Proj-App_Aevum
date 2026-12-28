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
closed=0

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
  local running
  running="$(xcrun simctl spawn "$device" launchctl list | awk -v app="$bundle" 'index($0, app) && $1 ~ /^[0-9]+$/' || true)"
  if [ -z "$running" ]; then
    echo "::error::Aevum closed by itself on $name."
    local report="" file
    for file in "$HOME/Library/Logs/DiagnosticReports"/Aevum*.ips; do
      if [ -f "$file" ] && { [ -z "$report" ] || [ "$file" -nt "$report" ]; }; then report="$file"; fi
    done
    if [ -n "$report" ]; then
      head -c 6000 "$report"
      grep -n -A 60 '"triggered"' "$report" | head -200 || true
    fi
    closed=1
  fi
  if [ -z "${DISPLAYS:-}" ]; then
    xcrun simctl io "$device" screenshot "$output/$name.png"
  else
    for display in $DISPLAYS; do
      xcrun simctl io "$device" screenshot --display="$display" "$output/$name-display$display.png"
    done
  fi
}

# Every screen, in Apple's light mode and then in its dark mode. Vision Pro has
# neither: its windows are glass.
every_screen() {
  local ending="${1:-}"
  shoot "1-sign-in$ending" -demo-signed-out
  shoot "2-welcome$ending" -demo-new
  shoot "13-home$ending" -demo-screen home
  shoot "3-photos$ending" -demo-screen photos
  shoot "4-tree$ending" -demo-screen tree
  shoot "5-person$ending" -demo-screen person
  shoot "21-repair$ending" -demo-screen repair
  shoot "19-hidden$ending" -demo-screen hidden
  shoot "6-photo$ending" -demo-screen photo
  shoot "7-sharing$ending" -demo-screen sharing
  shoot "20-passing-on$ending" -demo-screen passing-on
  shoot "11-export$ending" -demo-screen export
  shoot "22-news$ending" -demo-screen news
  shoot "16-map$ending" -demo-screen map
  shoot "17-faces$ending" -demo-screen faces
  shoot "18-record$ending" -demo-screen records
  shoot "14-search$ending" -demo-screen search
}

setting ui "$device" appearance light
every_screen
if xcrun simctl ui "$device" appearance dark 2>/dev/null; then
  every_screen -dark
fi
setting ui "$device" content_size accessibility-large
shoot 9-tree-large-text -demo-screen tree
shoot 15-home-large-text -demo-screen home
setting ui "$device" content_size large
setting ui "$device" appearance light
exit "$closed"
