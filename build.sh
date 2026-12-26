#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${BUILD_DIR:-build}/Desktop Namer.app"
mkdir -p "$app/Contents/MacOS"
flags=(-swift-version 6 -target "$(uname -m)-apple-macosx14.0")
xcrun swiftc "${flags[@]}" -O Sources/*.swift -o "$app/Contents/MacOS/DesktopNamer"
cp Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
