#!/usr/bin/env bash
# Regenerates every app icon from tool/icons/make_svgs.py. Run from anywhere, on macOS
# (it rasterises with AppKit through swift, and checks the Liquid Glass icon with Xcode's
# ictool). The outputs are committed, so nothing has to run before a build:
#
#   assets/icon/*.svg                       the flat sources (and Linux's scalable icon)
#   apps/apple/Raindrop/AppIcon.icon        Liquid Glass, iOS, iPadOS and macOS 26+ (Xcode compiles it)
#   apps/apple/.../AppIcon.appiconset       iOS and iPadOS 17-18: light, dark and tinted, 1024 single-size; macOS 14-15
#   apps/apple/.../MenuBarIcon.imageset     the menu bar item's template image
#   apps/android/.../mipmap-*               adaptive icon: background, foreground, monochrome
#   apps/desktop/raindrop.ico               Windows, 16-256px
#   packaging/linux/raindrop.{png,svg}      hicolor 512px and scalable
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HERE="$ROOT/tool/icons"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$ROOT"

SRC=assets/icon
python3 -I "$HERE/make_svgs.py" "$SRC" "$WORK/AppIcon.icon"

APPLE=apps/apple/Raindrop
rm -rf "$APPLE/AppIcon.icon"
cp -R "$WORK/AppIcon.icon" "$APPLE/AppIcon.icon"

ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [ -x "$ICTOOL" ]; then
  "$ICTOOL" "$WORK/AppIcon.icon" --export-image --output-file "$WORK/check.png" \
    --platform iOS --rendition Default --width 64 --height 64 --scale 1 >/dev/null
else
  echo "warning: Icon Composer's ictool not found; AppIcon.icon was not checked" >&2
fi

swiftc -O "$HERE/render.swift" -o "$WORK/render"
render() { "$WORK/render" "$SRC/$1" "$2" "$3" ${4:-}; }

# iOS and iPadOS before 26: one 1024 image per appearance, from which Xcode derives every size and idiom. macOS before
# 26: every size.
SET=$APPLE/Assets.xcassets/AppIcon.appiconset
rm -rf "$SET"
mkdir -p "$SET"
render icon_full.svg "$SET/AppIcon.png" 1024 opaque
render icon_ios_dark.svg "$SET/AppIcon-Dark.png" 1024
render icon_ios_tinted.svg "$SET/AppIcon-Tinted.png" 1024 opaque
for s in 16 32 64 128 256 512 1024; do render icon_macos.svg "$SET/app_icon_$s.png" "$s"; done
cp "$HERE/apple-appiconset.json" "$SET/Contents.json"

# The macOS menu bar item: an 18pt template image, at 1x and 2x.
SET=$APPLE/Assets.xcassets/MenuBarIcon.imageset
mkdir -p "$SET"
render macos_menubar.svg "$SET/menubar_18.png" 18
render macos_menubar.svg "$SET/menubar_36.png" 36
cp "$HERE/menubar-imageset.json" "$SET/Contents.json"

# Android: adaptive layers at 108dp, which every launcher since Android 8 takes.
RES=apps/android/app/src/main/res
for d in mdpi:1 hdpi:1.5 xhdpi:2 xxhdpi:3 xxxhdpi:4; do
  dir="$RES/mipmap-${d%%:*}"; f="${d##*:}"
  px() { python3 -c "print(round($1 * $f))"; }
  mkdir -p "$dir"
  render android_background.svg "$dir/ic_launcher_background.png" "$(px 108)"
  render android_foreground.svg "$dir/ic_launcher_foreground.png" "$(px 108)"
  render android_monochrome.svg "$dir/ic_launcher_monochrome.png" "$(px 108)"
done
mkdir -p "$RES/mipmap-anydpi"
cp "$HERE/ic_launcher.xml" "$RES/mipmap-anydpi/ic_launcher.xml"

# Windows.
mkdir -p "$WORK/ico"
for s in 16 24 32 48 64 128 256; do render icon_rounded.svg "$WORK/ico/$s.png" "$s"; done
python3 -I "$HERE/make_ico.py" apps/desktop/raindrop.ico "$WORK"/ico/{16,24,32,48,64,128,256}.png

# Linux.
render icon_rounded.svg packaging/linux/raindrop.png 512
cp "$SRC/icon_rounded.svg" packaging/linux/raindrop.svg

echo "Icons regenerated."
