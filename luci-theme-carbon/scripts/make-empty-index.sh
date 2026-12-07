#!/bin/sh
# Create and verify a signed empty APK v3 repository index (0 packages).
# Used offline with --repositories-file so tagged entries in /etc/apk/world
# (e.g. pkg@customfeed) do not abort local apk add transactions.
# Usage: sh scripts/make-empty-index.sh PRIVATE_KEY PUBLIC_KEY OUTPUT.adb
set -eu

[ "$#" -eq 3 ] || { echo "Usage: $0 PRIVATE_KEY PUBLIC_KEY OUTPUT.adb" >&2; exit 1; }
private_key=$1
public_key=$2
output=$3
[ -s "$private_key" ] && [ -s "$public_key" ] || { echo "Signing key is missing" >&2; exit 1; }
command -v apk >/dev/null 2>&1 || { echo "apk-tools 3 is required" >&2; exit 1; }

umask 077
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
mkdir "$work/keys"
cp "$public_key" "$work/keys/carbon-apk.pem"

# -c none avoids compression formats OpenWrt's apk-mbedtls may not support;
# --description keeps the ADB index block non-empty so apk accepts 0 packages.
apk mkndx -c none --description "empty" --sign-key "$private_key" --output "$work/empty.adb" >/dev/null
apk --keys-dir "$work/keys" --repositories-file /dev/null --no-network verify "$work/empty.adb" >/dev/null
apk --keys-dir "$work/keys" --repositories-file /dev/null --no-network adbdump "$work/empty.adb" > "$work/dump"
! grep -q '^packages:' "$work/dump" || { echo "Expected an empty index with 0 packages" >&2; exit 1; }

mkdir -p "$(dirname "$output")"
cat "$work/empty.adb" > "$output"
chmod 644 "$output"
printf 'Created and verified empty index: %s\n' "$output"
