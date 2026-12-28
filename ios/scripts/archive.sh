#!/usr/bin/env bash
# Archives the release version of the app for one platform, then checks what came
# out, so a wrong bundle ID or a missing device is caught before an upload.
#
# Usage: archive.sh <iOS|visionOS> <archive path> <build setting>...
#   e.g. archive.sh iOS /tmp/Aevum.xcarchive CODE_SIGNING_ALLOWED=NO
# Uses BUILD_NUMBER when it is set.
set -euo pipefail

platform="${1:?usage: archive.sh <iOS|visionOS> <archive path> <setting>...}"
archive="${2:?usage: archive.sh <iOS|visionOS> <archive path> <setting>...}"
shift 2
scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
temp="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
settings=("CURRENT_PROJECT_VERSION=${BUILD_NUMBER:-1}" COMPILER_INDEX_STORE_ENABLE=NO "$@")

case "$platform" in
  iOS) families="1 2" ;;
  visionOS)
    families="7"
    # Google ships Firestore for visionOS as source only. The cache spares the
    # next archive most of that build.
    export FIREBASE_SOURCE_FIRESTORE=1
    settings+=(COMPILATION_CACHE_ENABLE_CACHING=YES "COMPILATION_CACHE_CAS_PATH=$temp/CompilationCache")
    ;;
  *) echo "Unknown platform: $platform" >&2; exit 64 ;;
esac

"$scripts/ci-xcodebuild.sh" "archive-$platform" archive \
  -project "$scripts/../Aevum.xcodeproj" -scheme Aevum -configuration Release \
  -destination "generic/platform=$platform" \
  -archivePath "$archive" -derivedDataPath "$temp/DerivedData" \
  "${settings[@]}"

info="$archive/Products/Applications/Aevum.app/Info.plist"
value() { /usr/libexec/PlistBuddy -c "Print :$1" "$info"; }
expect() {
  if [ "$2" != "$3" ]; then
    echo "::error::$1 is \"$2\", expected \"$3\"."
    exit 1
  fi
  echo "$1: $2"
}
expect "Bundle ID" "$(value CFBundleIdentifier)" "app.aevum.aevumNative"
expect "Build number" "$(value CFBundleVersion)" "${BUILD_NUMBER:-1}"
expect "Devices" "$(value UIDeviceFamily | tr -dc '0-9\n' | xargs)" "$families"
echo "Version: $(value CFBundleShortVersionString), for $platform $(value MinimumOSVersion) and later"
# Made-up data belongs to debug builds only.
if grep -q "Christmas at Clara" "$archive/Products/Applications/Aevum.app/Aevum"; then
  echo "::error::The release build contains the demo family."
  exit 1
fi
