#!/bin/sh
# Rebuild the icons from app/icons/source. Needs librsvg and ImageMagick.
#   small.svg  the app's icon, for Windows and the About page
#   tray.svg   one color, for the menu bar
# The Mac's icon is app/icons/AppIcon.icon, which Xcode builds itself. Open it in
# Icon Composer to change it.
set -eu
cd "$(dirname "$0")/.."
src=app/icons/source out=app/icons
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
png() { rsvg-convert -w "$2" -h "$2" "$src/$1.svg" -o "$3"; }

set --
for size in 16 20 24 32 40 48 64 256; do
  png small $size "$tmp/$size.png"
  set -- "$@" "$tmp/$size.png"
done
magick "$@" "$out/icon.ico"

png tray 64 "$out/tray-template.png"
png small 160 app/assets/icon.png

# The glow behind the wave in the Mac icon, as a mask that icon.json colors.
mac=$out/AppIcon.icon/Assets
rsvg-convert -w 1024 -h 1024 "$mac/wave.svg" -o "$tmp/wave.png"
rsvg-convert -w 1024 -h 1024 "$mac/bar.svg" -o "$tmp/bar.png"
magick "$tmp/wave.png" "$tmp/bar.png" -composite -alpha extract "$tmp/shape.png"
magick "$tmp/shape.png" -blur 0x60 -normalize "$tmp/wide.png"
magick "$tmp/shape.png" -blur 0x20 "$tmp/near.png"
magick "$tmp/wide.png" "$tmp/near.png" -evaluate-sequence mean "$tmp/glow.png"
magick -size 1024x1024 xc:white "$tmp/glow.png" \
  -alpha off -compose copy-opacity -composite -depth 8 -strip "PNG32:$mac/halo.png"
