#!/bin/bash
# Only needed to regenerate the public documentation. No display capture.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v ffmpeg >/dev/null || { echo "Install ffmpeg to regenerate the GIF." >&2; exit 1; }
work=$(mktemp -d "$PWD/.nook-preview.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
xcrun swiftc -swift-version 5 -DTESTING -Onone -whole-module-optimization Sources/*.swift Scripts/Showcase.swift -o "$work/Showcase"
"$work/Showcase" "$work"
ffmpeg -v error -f concat -i "$work/frames.txt" -filter_complex \
  'scale=1152:-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full:reserve_transparent=1[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle' \
  -fps_mode vfr -loop 0 "$work/Nook-demo.gif"
mkdir -p Docs
cp "$work/Nook.png" "$work/Nook-demo.gif" Docs/
