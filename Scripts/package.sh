#!/bin/bash
# Build from source, regardless of which app or identity the developer uses locally.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && ! -L dist ]] || exit 1
arch=$(uname -m)
base="Nook-$version-$arch-adhoc.dmg"
mkdir -p dist
work=$(mktemp -d "$PWD/.nook-package.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
Scripts/build.sh --adhoc
Scripts/verify-app.sh
mkdir "$work/volume"
ditto --noextattr --noqtn build/Nook.app "$work/volume/Nook.app"
ln -s /Applications "$work/volume/Applications"
hdiutil create -quiet -fs HFS+ -volname Nook -format UDZO -srcfolder "$work/volume" "$work/$base"
hdiutil verify -quiet "$work/$base"
(cd "$work"; shasum -a 256 "$base" > "$base.sha256")
mv "$work/$base" "$work/$base.sha256" dist/
echo "Created dist/$base (ad hoc, not notarized)"
