#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${BUILD_DIR:-build}"
mkdir -p "$out"
flags=(-swift-version 6 -target "$(uname -m)-apple-macosx14.0")
xcrun swiftc "${flags[@]}" Sources/{Spaces,Monitor}.swift Tests/main.swift -o "$out"/tests
"$out"/tests
# UI tests are opt-in. The default suite never opens windows or renders previews.
if [[ "${1:-}" == "--ui" ]]; then
    shift
    xcrun swiftc "${flags[@]}" Sources/{Spaces,Monitor,Controller,Views,Pencils,Strips,GlassSelection,StripView,LiquidMetal}.swift Tests/UI/main.swift -o "$out"/ui-tests
    "$out"/ui-tests "$@"
fi
