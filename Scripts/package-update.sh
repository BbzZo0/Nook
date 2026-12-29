#!/bin/bash
# Package the verified public build produced by build.sh --adhoc or package.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/verify-app.sh
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
key=$(plutil -extract NookUpdatePublicKey raw Resources/Info.plist)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && ! -L dist ]] || exit 1
[[ $key == "$(plutil -extract NookUpdatePublicKey raw build/Nook.app/Contents/Info.plist)" ]] || exit 1
mkdir -p dist
work=$(mktemp -d "$PWD/.nook-update.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
file="Nook-$version-$(uname -m).zip"
ditto -c -k --keepParent --norsrc build/Nook.app "$work/$file"
xcrun swift Scripts/SignUpdate.swift "$work/$file" "$key" > "$work/$file.sig"
mv "$work/$file" "$work/$file.sig" dist/
echo "Created dist/$file and dist/$file.sig"
