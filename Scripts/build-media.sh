#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../Vendor/MediaRemoteAdapter"
dest="$1/MediaRemoteAdapter.framework"
version="$dest/Versions/A"
mkdir -p "$version/Resources"
xcrun clang -O2 -fobjc-arc -dynamiclib -mmacosx-version-min=14.0 -Iinclude -Isrc \
    -install_name '@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter' \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    src/adapter/*.m src/private/*.m src/utility/*.m -o "$version/MediaRemoteAdapter"
cat > "$version/Resources/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.vandenbe.MediaRemoteAdapter</string>
<key>CFBundleName</key><string>MediaRemoteAdapter</string>
<key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
ln -s A "$dest/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$dest/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$dest/Resources"
signing=(--sign "$2")
if [[ $2 != "-" ]]; then signing+=(--keychain "$3"); fi
/usr/bin/codesign --force --timestamp=none "${signing[@]}" "$dest"
