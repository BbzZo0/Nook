#!/bin/bash
# Build one public app per invocation. Only the requested archives leave staging.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    "") mode=dmg ;;
    --with-update) mode=both ;;
    --update-only) mode=update ;;
    *) echo "Usage: $0 [--with-update | --update-only]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || exit 2
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && ! -L dist ]] || exit 1
base="Nook-$version-$(uname -m)"
mkdir -p dist
work=$(mktemp -d "${TMPDIR:-/tmp}/.nook-package.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

Scripts/build.sh --adhoc --stage "$work"
app="$work/public/Nook.app"
Scripts/verify-app.sh "$app"
artifacts=()
if [[ $mode != dmg ]]; then
    key=$(plutil -extract NookUpdatePublicKey raw Resources/Info.plist)
    [[ $key == "$(plutil -extract NookUpdatePublicKey raw "$app/Contents/Info.plist")" ]] || exit 1
    file="$base.zip"
    ditto -c -k --keepParent --norsrc "$app" "$work/$file"
    xcrun swift Scripts/SignUpdate.swift "$work/$file" "$key" > "$work/$file.sig"
    artifacts+=("$work/$file" "$work/$file.sig")
fi
if [[ $mode != update ]]; then
    file="$base-adhoc.dmg"
    mkdir "$work/volume"
    ditto --noextattr --noqtn "$app" "$work/volume/Nook.app"
    ln -s /Applications "$work/volume/Applications"
    hdiutil create -quiet -fs HFS+ -volname Nook -format UDZO -srcfolder "$work/volume" "$work/$file"
    hdiutil verify -quiet "$work/$file"
    (cd "$work"; shasum -a 256 "$file" > "$file.sha256")
    artifacts+=("$work/$file" "$work/$file.sha256")
fi
mv "${artifacts[@]}" dist/
printf 'Created dist/%s (ad hoc, not notarized)\n' "${artifacts[@]##*/}"
