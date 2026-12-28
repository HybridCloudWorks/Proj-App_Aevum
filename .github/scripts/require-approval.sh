#!/usr/bin/env bash
# Stops a release unless it runs from main and GitHub will wait for an approval.
# Without this, an environment that nobody set up lets everything straight through.
#
# Usage: require-approval.sh <environment>
# Needs GH_TOKEN with "actions: read".
set -euo pipefail

environment="${1:?usage: require-approval.sh <environment>}"
if [ "${GITHUB_REF:?}" != "refs/heads/main" ]; then
  echo "::error::Start this from the main branch, not from $GITHUB_REF."
  exit 1
fi
reviewers="$(gh api "repos/${GITHUB_REPOSITORY:?}/environments/$environment" \
  --jq '[.protection_rules[]? | select(.type == "required_reviewers") | .reviewers[]?] | length' 2>/dev/null || true)"
if ! [ "${reviewers:-0}" -gt 0 ] 2>/dev/null; then
  echo "::error::The \"$environment\" environment has no required reviewer, so nobody would be asked. Add one: docs/release/releasing.md"
  exit 1
fi
echo "The \"$environment\" environment asks for an approval."
