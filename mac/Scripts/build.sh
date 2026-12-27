#!/bin/sh
# Builds build/NetSpeed.app. Pass "install" to copy it to ~/Applications and open it.
set -eu
cd "$(dirname "$0")/.."
app="build/NetSpeed.app"
rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset

swift Scripts/make-icon.swift build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s * 2)) $((s * 2)) build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"

# Universal binary: Apple silicon and Intel.
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos15.0" Sources/*.swift -o "build/NetSpeed-$arch"
done
lipo -create build/NetSpeed-arm64 build/NetSpeed-x86_64 -output "$app/Contents/MacOS/NetSpeed"
rm build/NetSpeed-arm64 build/NetSpeed-x86_64
cp Scripts/Info.plist "$app/Contents/Info.plist"
# GitHub numbers each build; the app compares that number to know when there is a newer one.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.${BUILD_NUMBER:-0}" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER:-0}" "$app/Contents/Info.plist"
codesign --force -s - "$app"
echo "Built $app"

if [ "${1:-}" = "install" ]; then
  pkill -x NetSpeed || true
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/NetSpeed.app"
  cp -R "$app" "$HOME/Applications/"
  open "$HOME/Applications/NetSpeed.app"
  echo "Installed to ~/Applications"
fi
