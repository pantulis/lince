#!/bin/bash
# Renders design/dmg-background.svg into design/dmg-background.tiff, a 1x + 2x (Retina) image that
# Finder picks the right resolution from. Needs rsvg-convert (brew install librsvg).
set -euo pipefail
D="$(cd "$(dirname "$0")/.." && pwd)/design"
tmp=$(mktemp -d)
rsvg-convert -w 660 -h 452 "$D/dmg-background.svg" -o "$tmp/bg.png"
rsvg-convert -w 1320 -h 904 "$D/dmg-background.svg" -o "$tmp/bg@2x.png"
tiffutil -cathidpicheck "$tmp/bg.png" "$tmp/bg@2x.png" -out "$D/dmg-background.tiff" 2>/dev/null
rm -rf "$tmp"
echo "Wrote $D/dmg-background.tiff"
