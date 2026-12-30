#!/bin/bash
# Inspect a public build, including a mounted disk image, without launching it.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
app=${1:-"$root/build/Nook.app"}
contents="$app/Contents"
codesign --verify --strict --deep "$app"
for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion; do
    expected=$(plutil -extract "$key" raw "$root/Resources/Info.plist")
    [[ "$(plutil -extract "$key" raw "$contents/Info.plist")" == "$expected" ]] || {
        echo "Unexpected $key in $app" >&2; exit 1
    }
done
resources="$contents/Resources"
cmp "$root/LICENSE" "$resources/Nook-LICENSE.txt"
cmp "$root/Resources/Island-LICENSE.txt" "$resources/Island-LICENSE.txt"
cmp "$root/Vendor/MediaRemoteAdapter/LICENSE" "$resources/MediaRemoteAdapter-LICENSE.txt"
cmp "$root/Vendor/MediaRemoteAdapter/bin/mediaremote-adapter.pl" "$resources/mediaremote-adapter.pl"
for exe in MacOS/Nook Helpers/NookUnpack Helpers/NookOCR Helpers/NookTransform Frameworks/MediaRemoteAdapter.framework/MediaRemoteAdapter; do
    test -x "$contents/$exe"
    lipo "$contents/$exe" -verify_arch "$(uname -m)"
done
test -s "$resources/Nook.icns"
echo "Verified $app"
