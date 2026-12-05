#!/bin/bash
# Renders design/AppIcon.svg into every PNG size of App/Assets.xcassets/AppIcon.appiconset.
# Needs rsvg-convert (brew install librsvg).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SVG="$ROOT/design/AppIcon.svg"
OUT="$ROOT/App/Assets.xcassets/AppIcon.appiconset"
command -v rsvg-convert >/dev/null || { echo "rsvg-convert not found (brew install librsvg)" >&2; exit 1; }
for size in 16 32 64 128 256 512 1024; do
    rsvg-convert -w "$size" -h "$size" "$SVG" -o "$OUT/icon_$size.png"
done
echo "Wrote icon_{16,32,64,128,256,512,1024}.png to $OUT"
