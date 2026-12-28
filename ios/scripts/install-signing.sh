#!/usr/bin/env bash
# Puts the distribution certificate, the App Store profile and the upload key on a
# hosted Mac for one release. testflight.yml removes them again.
#
# Needs CERT, PROFILE and KEY (each base64), CERT_PASSWORD, KEY_ID and TEAM_ID.
# Tells later steps KEYCHAIN_PATH, PROFILE_PATH, PROFILE_NAME, KEY_PATH and
# EXPORT_OPTIONS. Prints names and dates, never a key.
set -euo pipefail

ios="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
signing="${RUNNER_TEMP:?}/signing"
bundle="app.aevum.aevumNative"
mkdir -p "$signing"
chmod 700 "$signing"

echo "== Certificate"
keychain="$signing/release.keychain-db"
keychain_password="$(uuidgen)"
printf '%s' "$CERT" | base64 --decode > "$signing/certificate.p12"
security create-keychain -p "$keychain_password" "$keychain"
echo "KEYCHAIN_PATH=$keychain" >> "$GITHUB_ENV"
# Long enough for the first Vision Pro build, which takes hours.
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$signing/certificate.p12" -P "$CERT_PASSWORD" -t cert -f pkcs12 \
  -k "$keychain" -T /usr/bin/codesign -T /usr/bin/security
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" > /dev/null
security list-keychains -d user -s "$keychain" login.keychain-db
security find-identity -v -p codesigning "$keychain"

echo "== Profile"
printf '%s' "$PROFILE" | base64 --decode > "$signing/profile"
security cms -D -i "$signing/profile" > "$signing/profile.plist"
read_profile() { /usr/libexec/PlistBuddy -c "Print :$1" "$signing/profile.plist"; }
name="$(read_profile Name)"
app_id="$(read_profile Entitlements:application-identifier)"
echo "$name, for $app_id, until $(read_profile ExpirationDate)"
if [ "$app_id" != "$TEAM_ID.$bundle" ]; then
  echo "::error::This profile is for $app_id, not for $TEAM_ID.$bundle."
  exit 1
fi
for entitlement in com.apple.developer.applesignin com.apple.developer.devicecheck.appattest-environment; do
  if ! read_profile "Entitlements:$entitlement" > /dev/null 2>&1; then
    echo "::error::The profile lacks $entitlement. Turn it on for the bundle ID, then make the profile again."
    exit 1
  fi
done
profiles="$HOME/Library/MobileDevice/Provisioning Profiles"
mkdir -p "$profiles"
profile_path="$profiles/$(read_profile UUID).mobileprovision"
cp "$signing/profile" "$profile_path"
{
  echo "PROFILE_PATH=$profile_path"
  echo "PROFILE_NAME=$name"
} >> "$GITHUB_ENV"

echo "== Upload key"
printf '%s' "$KEY" | base64 --decode > "$signing/AuthKey_$KEY_ID.p8"
echo "KEY_PATH=$signing/AuthKey_$KEY_ID.p8" >> "$GITHUB_ENV"

options="$signing/ExportOptions.plist"
cp "$ios/ExportOptions.plist" "$options"
plutil -insert teamID -string "$TEAM_ID" "$options"
/usr/libexec/PlistBuddy -c "Add :provisioningProfiles dict" "$options"
/usr/libexec/PlistBuddy -c "Add :provisioningProfiles:$bundle string $name" "$options"
plutil -lint "$options"
echo "EXPORT_OPTIONS=$options" >> "$GITHUB_ENV"
