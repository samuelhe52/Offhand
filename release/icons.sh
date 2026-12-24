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
