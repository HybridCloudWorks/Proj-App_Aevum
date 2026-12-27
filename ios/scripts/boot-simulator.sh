#!/usr/bin/env bash
# Boots the newest simulator whose name matches and waits until it is ready.
# Tests must not start on a simulator that is still booting.
#
# Usage: boot-simulator.sh <regular expression for the whole name>
#   e.g. boot-simulator.sh "iPhone Duo"
# Writes SIMULATOR_UDID to $GITHUB_ENV when that is set.
set -euo pipefail

pattern="${1:?usage: boot-simulator.sh <regular expression for the name>}"
udid="$(xcrun simctl list devices available -j | PATTERN="$pattern" python3 -c '
import json, os, re, sys
pattern = re.compile(os.environ["PATTERN"])
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    match = re.search(r"-(\d+)-(\d+)$", runtime)
    if not match:
        continue
    version = tuple(int(part) for part in match.groups())
    found += [(version, device["name"], device["udid"]) for device in devices if pattern.fullmatch(device["name"])]
print(max(found)[2] if found else "")
')"
if [ -z "$udid" ]; then
  echo "No available simulator matches \"$pattern\". There are:" >&2
  xcrun simctl list devices available >&2
  exit 1
fi
xcrun simctl bootstatus "$udid" -b
xcrun simctl list devices | grep "$udid"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "SIMULATOR_UDID=$udid" >> "$GITHUB_ENV"
fi
