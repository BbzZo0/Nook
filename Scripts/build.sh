#!/bin/bash
# No flags: stable local identity for day-to-day use.
# --adhoc: standalone preview for CI or a checkout without a local build.
# --adhoc --stage DIR: build into a fresh, package-owned directory.
set -euo pipefail
cd "$(dirname "$0")/.."
keychain=""
scratch="$PWD"
if [[ $# == 1 && $1 == --adhoc ]] || [[ $# == 3 && $1 == --adhoc && $2 == --stage ]]; then
    if [[ $# == 3 ]]; then
        # Never replace an existing bundle when packaging.
        [[ -d "$3" && ! -L "$3" ]] || exit 1
        scratch=$(cd "$3" && pwd -P)
        mkdir "$scratch/public"
        output="$scratch/public/Nook.app"
    else
        [[ ! -L build ]] || { echo "Refusing a symlinked build directory" >&2; exit 1; }
        if [[ -e Nook.app || -L Nook.app ]]; then
            echo "已有本机版 Nook.app。如需打包请运行 Scripts/package.sh。" >&2
            exit 1
        fi
        mkdir -p build
        output="$PWD/build/Nook.app"
    fi
    bundle=$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)
    identity="-"
    signing=(--sign -)
elif [[ $# == 0 ]]; then
    output="$PWD/Nook.app"
    if [[ ! -e "$output" && ( -e build/Nook.app || -L build/Nook.app ) ]]; then
        echo "已有试用版 build/Nook.app。请先将它移出项目，再构建本机版。" >&2
        exit 1
    fi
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
work=$(mktemp -d "$scratch/.nook-build.XXXXXX")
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
xcrun swiftc Scripts/Icon.swift Sources/Palette.swift -o "$work/Icon"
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
