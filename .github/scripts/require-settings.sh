#!/usr/bin/env bash
# Names every setting that is missing, without printing any value.
#
# Usage: require-settings.sh <name of an environment variable>...
set -euo pipefail

missing=()
for name in "$@"; do
  [ -n "${!name:-}" ] || missing+=("$name")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "::error::Missing in GitHub's settings: ${missing[*]}. See docs/release/releasing.md"
  exit 1
fi
echo "All settings are there."
