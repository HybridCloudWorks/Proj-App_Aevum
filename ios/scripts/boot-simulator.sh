#!/usr/bin/env bash
# Boots the newest available simulator of one kind and waits until it is ready.
# Tests must not start on a simulator that is still booting.
#
# Usage: boot-simulator.sh <iPhone|iPad>
# Writes SIMULATOR_UDID to $GITHUB_ENV when that is set.
set -euo pipefail

kind="${1:?usage: boot-simulator.sh <iPhone|iPad>}"
udid="$(xcrun simctl list devices available -j | KIND="$kind" python3 -c '
import json, os, re, sys
kind = os.environ["KIND"]
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match:
        continue
    version = tuple(int(part) for part in match.groups())
    found += [(version, device["name"], device["udid"]) for device in devices if device["name"].startswith(kind)]
print(max(found)[2] if found else "")
')"
if [ -z "$udid" ]; then
  echo "No available $kind simulator was found." >&2
  exit 1
fi
xcrun simctl bootstatus "$udid" -b
xcrun simctl list devices | grep "$udid"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "SIMULATOR_UDID=$udid" >> "$GITHUB_ENV"
fi
