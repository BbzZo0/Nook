#!/bin/bash
# No flags: stable local identity for day-to-day use.
# --adhoc: independent preview for CI and packaging, no Keychain access.
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/Nook.app"
keychain=""
if [[ $# == 1 && $1 == --adhoc ]]; then
    [[ ! -L build ]] || { echo "Refusing a symlinked build directory" >&2; exit 1; }
    mkdir -p build
    output="$PWD/build/Nook.app"
    bundle=$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)
    identity="-"
    signing=(--sign -)
elif [[ $# == 0 ]]; then
    bundle=$(Scripts/bundle-id.sh)
    identity="Nook Local Signing ($bundle)"
    keychain="$HOME/Library/Keychains/login.keychain-db"
    if ! /usr/bin/security find-certificate -c "$identity" "$keychain" >/dev/null 2>&1; then
        echo "未找到本机签名证书。首次构建请运行 Scripts/setup-signing.sh，或使用 --adhoc 在 build/ 中试用。" >&2
        exit 1
    fi
    signing=(--keychain "$keychain" --sign "$identity")
else
    echo "Usage: $0 [--adhoc]" >&2
    exit 2
fi
work=$(mktemp -d "$PWD/.nook-build.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
app="$work/Nook.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$work/Nook.iconset"
target="$(uname -m)-apple-macosx14.0"
mkdir -p "$app/Contents/Helpers"
xcrun clang -target "$target" -O2 -Wall -Wextra Scripts/Unpack.c -larchive -liconv -o "$app/Contents/Helpers/NookUnpack"
/usr/bin/codesign --force --timestamp=none "${signing[@]}" "$app/Contents/Helpers/NookUnpack"
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library -O Scripts/Transform.swift -o "$app/Contents/Helpers/NookTransform"
/usr/bin/codesign --force --timestamp=none "${signing[@]}" "$app/Contents/Helpers/NookTransform"
xcrun swiftc -target "$target" -swift-version 5 -O Scripts/Recognize.swift -o "$app/Contents/Helpers/NookOCR"
/usr/bin/codesign --force --timestamp=none "${signing[@]}" "$app/Contents/Helpers/NookOCR"
xcrun swiftc -target "$target" -swift-version 5 -O -whole-module-optimization Sources/*.swift -o "$app/Contents/MacOS/Nook"
xcrun swiftc Scripts/Icon.swift Sources/Style.swift -o "$work/Icon"
"$work/Icon" "$work/Nook.iconset"
iconutil --convert icns "$work/Nook.iconset" --output "$app/Contents/Resources/Nook.icns"
Scripts/build-media.sh "$app/Contents/Frameworks" "$identity" "$keychain"
cp Vendor/MediaRemoteAdapter/bin/mediaremote-adapter.pl "$app/Contents/Resources/"
cp Vendor/MediaRemoteAdapter/LICENSE "$app/Contents/Resources/MediaRemoteAdapter-LICENSE.txt"
cp Resources/Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string "$bundle" "$app/Contents/Info.plist"
if [[ "$identity" != "-" ]]; then
    plutil -insert NookLocalBuild -bool true "$app/Contents/Info.plist"
fi
cp LICENSE "$app/Contents/Resources/Nook-LICENSE.txt"
cp Resources/Island-LICENSE.txt "$app/Contents/Resources/"
/usr/bin/codesign --force --timestamp=none "${signing[@]}" \
    --entitlements Resources/Nook.entitlements "$app"
/usr/bin/codesign --verify --deep --strict "$app"
if [[ -e "$output" || -L "$output" ]]; then
    if [[ -L "$output" || "$(plutil -extract CFBundleIdentifier raw "$output/Contents/Info.plist")" != "$bundle" ]]; then
        echo "Refusing to replace an unrelated app at $output" >&2
        exit 1
    fi
    previous=$(/usr/bin/codesign -d -r- "$output" 2>&1 | sed -nE 's/^(# )?designated => //p')
    if [[ "$previous" != cdhash\ * ]]; then
        [[ -n "$previous" ]] && /usr/bin/codesign --verify -R="($previous)" "$app" || {
            echo "签名身份与原应用不一致，已保留原应用。" >&2; exit 1
        }
    fi
    mv "$output" "$work/previous.app"
fi
if ! mv "$app" "$output"; then
    if [[ -d "$work/previous.app" ]]; then mv "$work/previous.app" "$output"; fi
    exit 1
fi
echo "已构建 $output"
