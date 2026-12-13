#!/bin/sh
set -eu
src=$(dirname "$0")
root="${1:?Provide the directory containing Cloud Studies.html}"
app="$root/Cloud Studies.app"
bundle="$app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp "$root/Cloud Studies.html" "$bundle/Resources/"
cat > "$bundle/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.cauliflower.cloudstudies</string>
<key>CFBundleName</key><string>Cloud Studies</string>
<key>CFBundleExecutable</key><string>Inspector</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
repo="$src/../../.."
work=$(mktemp -d)
trap 'rm -f "$work/Live.o" && rmdir "$work"' EXIT
cp "$repo/shaders/Model.metal" "$repo/shaders/Renderer.metal" "$bundle/Resources/"
xcrun clang++ -std=c++17 -O3 -fobjc-arc -I"$repo/src" -c "$src/Live.mm" -o "$work/Live.o"
xcrun swiftc -import-objc-header "$src/Live.h" "$src/Inspector.swift" "$work/Live.o" \
    -lc++ -framework Metal -framework AppKit -o "$bundle/MacOS/Inspector"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$bundle/MacOS/Inspector" --check
