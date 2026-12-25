#!/bin/sh
# Redraws Resources/AppIcon.icns and Resources/AppIcon.png.
set -e
cd "$(dirname "$0")/.."
mkdir -p Resources
SET="$(mktemp -d)/AppIcon.iconset"
mkdir "$SET"
swift scripts/make-icon.swift Resources/AppIcon.png
for p in 16 32 128 256 512; do
    sips -z $p $p Resources/AppIcon.png --out "$SET/icon_${p}x${p}.png" >/dev/null
    sips -z $((p * 2)) $((p * 2)) Resources/AppIcon.png --out "$SET/icon_${p}x${p}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
