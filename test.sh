#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dir="$PWD/.build/test"
bundle="$dir/FoldTests.app/Contents"
mkdir -p "$bundle"/{MacOS,Resources}
cp Info.plist "$bundle/"
plutil -replace CFBundleIdentifier -string local.chale.Zheye.Tests "$bundle/Info.plist"
plutil -insert LSBackgroundOnly -bool true "$bundle/Info.plist"
cp Resources/* "$bundle/Resources/"
xcrun swiftc -j 6 -swift-version 5 -module-cache-path "$(mkdir -p .build/cache && cd .build/cache && pwd -P)" -D SELFTEST -target "$(uname -m)-apple-macosx13.0" Sources/*.swift Tests/*.swift -o "$bundle/MacOS/Zheye"
cd "$dir"
"$bundle/MacOS/Zheye"

