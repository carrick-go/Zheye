#!/bin/bash
# The bundle is built entirely offline with the system SDK.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/cache
cache="$(cd .build/cache && pwd -P)"
build="$PWD/.build"
bundle="$build/折页.app/Contents"
mkdir -p "$bundle"/{MacOS,Resources}
plutil -lint Info.plist
cp Info.plist "$bundle/"
cp Resources/* "$bundle/Resources/"
xcrun swiftc -module-cache-path "$cache" Tools/Icon.swift -o "$build/IconTool"
"$build/IconTool" "$build/AppIcon.iconset"
cp "$build/AppIcon.icns" "$bundle/Resources/"
for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -whole-module-optimization -module-cache-path "$cache" -target "$arch-apple-macosx13.0" Sources/*.swift -o "$build/Zheye-$arch"
done
xcrun lipo -create "$build/Zheye-arm64" "$build/Zheye-x86_64" -output "$bundle/MacOS/Zheye"
chmod 755 "$bundle/MacOS/Zheye"
codesign --force --sign - --timestamp=none "$build/折页.app"
codesign --verify --strict --verbose=2 "$build/折页.app"
xcrun lipo -archs "$bundle/MacOS/Zheye"
echo "$build/折页.app"

