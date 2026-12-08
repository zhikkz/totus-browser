#!/bin/bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Packages the app of an unsigned Xcode archive as an IPA with an ad-hoc signature (no
# certificate) and writes its SHA-256 next to it. Sideloading tools re-sign the app with the
# user's own certificate and read the entitlements to request from the ad-hoc signature, so it
# carries only the app group that lets the app and its extensions share data.
#
# Usage: package_ipa.sh ARCHIVE.xcarchive OUTPUT.ipa

set -euo pipefail

ARCHIVE=$1
OUTPUT=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")

SOURCE_APP=$(find "$ARCHIVE/Products/Applications" -maxdepth 1 -name "*.app" -print -quit)
if [ -z "$SOURCE_APP" ]; then
    echo "No app in $ARCHIVE" >&2
    exit 1
fi
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$SOURCE_APP/Info.plist")

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/Payload"
cp -R "$SOURCE_APP" "$WORK/Payload/"
APP="$WORK/Payload/$(basename "$SOURCE_APP")"

ENTITLEMENTS="$WORK/entitlements.plist"
/usr/libexec/PlistBuddy \
    -c "Add :com.apple.security.application-groups array" \
    -c "Add :com.apple.security.application-groups:0 string group.$BUNDLE_ID" \
    "$ENTITLEMENTS" >/dev/null

# Nested code is signed before the bundle that contains it: -depth lists contents first.
find "$APP" -depth \( -name "*.framework" -o -name "*.dylib" \) -print0 |
    while IFS= read -r -d '' code; do
        codesign --force --sign - --timestamp=none "$code"
    done
find "$APP" -depth -name "*.appex" -print0 |
    while IFS= read -r -d '' extension; do
        codesign --force --sign - --timestamp=none --entitlements "$ENTITLEMENTS" "$extension"
    done
codesign --force --sign - --timestamp=none --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict "$APP"

rm -f "$OUTPUT"
(cd "$WORK" && zip -qry "$OUTPUT" Payload)
(cd "$(dirname "$OUTPUT")" && shasum -a 256 "$(basename "$OUTPUT")" > "$(basename "$OUTPUT").sha256")
cat "$OUTPUT.sha256"
