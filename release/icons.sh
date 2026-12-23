#!/bin/sh
# Rebuild every icon from desktop/icons/source. Needs macOS, librsvg and ImageMagick.
#   app.svg    the Dock icon, with the margin macOS expects
#   small.svg  the same picture without the margin, for small sizes and Windows
#   tray.svg   one color, for the menu bar
set -eu
cd "$(dirname "$0")/.."
src=desktop/icons/source out=desktop/icons brand=ui/brand
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
png() { rsvg-convert -w "$2" -h "$2" "$src/$1.svg" -o "$3"; }

mkdir "$tmp/app.iconset"
for size in 16 32 128 256 512; do
  png app $size "$tmp/app.iconset/icon_${size}x$size.png"
  png app $((size * 2)) "$tmp/app.iconset/icon_${size}x$size@2x.png"
done
iconutil -c icns "$tmp/app.iconset" -o "$out/icon.icns"

set --
for size in 16 20 24 32 40 48 64 256; do
  png small $size "$tmp/$size.png"
  set -- "$@" "$tmp/$size.png"
done
magick "$@" "$out/icon.ico"

png small 32 "$out/32x32.png"
png small 128 "$out/128x128.png"
png small 256 "$out/128x128@2x.png"
for size in 16 20 24 32; do png small $size "$out/tray-$size.png"; done
png tray 64 "$out/tray-template.png"
png small 28 "$brand/app-icon-28.png"
png small 56 "$brand/app-icon-28@2x.png"
png small 160 "$brand/icon-160.png"
