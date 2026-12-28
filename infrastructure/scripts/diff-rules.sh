#!/usr/bin/env bash
# Shows how the security rules in this repository differ from the live ones.
#
# Usage: diff-rules.sh <project ID> <Firebase Storage bucket>
# Needs ACCESS_TOKEN, a Google token that may read the rules.
set -euo pipefail

project="${1:?usage: diff-rules.sh <project> <bucket>}"
bucket="${2:?usage: diff-rules.sh <project> <bucket>}"
: "${ACCESS_TOKEN:?ACCESS_TOKEN is not set}"
api="https://firebaserules.googleapis.com/v1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fetch() { # <path> <output>: prints the HTTP status
  curl --silent --show-error --output "$2" --write-out '%{http_code}' \
    --header "Authorization: Bearer $ACCESS_TOKEN" \
    --header "x-goog-user-project: $project" "$api/$1"
}

compare() { # <release> <file>
  local release="$1" file="$2" status ruleset
  echo "### $file"
  echo
  status="$(fetch "projects/$project/releases/$release" "$work/release.json")"
  if [ "$status" = 404 ]; then
    echo "No rules are live yet. This would be the first deployment."
    echo
    return
  elif [ "$status" != 200 ]; then
    echo "Google answered $status when asked for the live rules:" >&2
    cat "$work/release.json" >&2
    return 1
  fi
  ruleset="$(jq --raw-output .rulesetName "$work/release.json")"
  status="$(fetch "$ruleset" "$work/ruleset.json")"
  [ "$status" = 200 ] || { echo "Google answered $status for $ruleset" >&2; return 1; }
  jq --join-output '.source.files[0].content' "$work/ruleset.json" > "$work/live"
  if diff --unified "$work/live" "$file" > "$work/diff"; then
    echo "The live rules are the same."
  else
    echo '```diff'
    tail -n +3 "$work/diff"
    echo '```'
  fi
  echo
}

compare "cloud.firestore" firestore.rules
# The release name of a bucket holds a slash, which the address keeps as it is.
compare "firebase.storage/$bucket" storage.rules
