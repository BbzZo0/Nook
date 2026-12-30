#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "$PWD/.nook-test.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
adapter=Vendor/MediaRemoteAdapter
xcrun clang -O2 -fobjc-arc -Wall -Wextra -I"$adapter/include" -I"$adapter/src" -framework Foundation \
    Tests/MediaOwnership.m "$adapter/src/adapter/commands.m" "$adapter/src/adapter/keys.m" -o "$work/MediaOwnership"
"$work/MediaOwnership"
xcrun clang -O2 -Wall -Wextra Scripts/Unpack.c -larchive -liconv -o "$work/NookUnpack"
xcrun swiftc -swift-version 5 -parse-as-library -O Scripts/Transform.swift -o "$work/NookTransform"
xcrun swiftc -swift-version 5 -O Scripts/Recognize.swift -o "$work/NookOCR"
xcrun swiftc -swift-version 5 -DTESTING -O -whole-module-optimization Sources/*.swift Tests/*.swift -o "$work/NookTests"
"$work/NookTests" "$@"
