#!/usr/bin/env bash
# Fails unless a certificate file is exactly the "Apple Root CA - G3" that Apple
# ships with macOS, and prints that one if it isn't.
#
# Usage: check-apple-root.sh <file.cer>
set -euo pipefail

file="${1:?usage: check-apple-root.sh <file.cer>}"
roots=/System/Library/Keychains/SystemRootCertificates.keychain
apple="$(mktemp)"
trap 'rm -f "$apple"' EXIT

security find-certificate -c "Apple Root CA - G3" -p "$roots" | openssl x509 -outform der -out "$apple"
if ! cmp "$file" "$apple"; then
  echo "::error file=$file::This is not Apple's root certificate."
  openssl x509 -inform der -in "$apple" -noout -subject -enddate -fingerprint -sha256
  openssl base64 -in "$apple"
  exit 1
fi
openssl x509 -inform der -in "$file" -noout -subject -fingerprint -sha256
