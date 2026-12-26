#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${BUILD_DIR:-build}"
mkdir -p "$out"
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macosx14.0" \
    Sources/{Spaces,Monitor,Switcher,ClickSwitching,DesktopAdder,Controller,Views,Pencils,Strips,GlassSelection,StripView,LiquidMetal}.swift Tests/Layout/main.swift -o "$out"/layout-tests
"$out"/layout-tests
