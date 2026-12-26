#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${BUILD_DIR:-build}"
mkdir -p "$out"
flags=(-swift-version 6 -target "$(uname -m)-apple-macosx14.0")
xcrun swiftc "${flags[@]}" Sources/{Spaces,Monitor,Switcher,ClickSwitching,DesktopAdder}.swift Tests/main.swift -o "$out"/tests
"$out"/tests
# docs/click-switching.md says where the broad permission is used. This text
# search fails if that stops being true. It is a reminder, not a security audit.
count() { { grep -rhoE "$1" Sources || true; } | wc -l | tr -d ' '; }
if [[ "$(count '\.post\(tap:')" != 1 || "$(count 'AXIsProcessTrusted\(')" != 1 || "$(count 'AXIsProcessTrustedWithOptions')" != 1 ||
      "$(count 'AXUIElementCreateApplication\(')" != 1 || "$(count 'AXUIElementPerformAction')" != 1 ]] ||
    grep -rn 'AXUIElement' Sources --include='*.swift' --exclude=DesktopAdder.swift ||
    grep -rnE 'tapCreate|addGlobalMonitor|CGWindowList|ScreenCaptureKit|URLSession|NWConnection|NSAppleScript|Process\(\)' Sources; then
    echo "FAIL: permission use has changed. Update docs/click-switching.md and this check." >&2
    exit 1
fi
echo "PASS: one place each for key presses, the plus button and asking for access. A text search finds no input monitoring, screen capture or networking"
# UI tests are opt-in. The default suite never opens windows or renders previews.
if [[ "${1:-}" == "--ui" ]]; then
    shift
    xcrun swiftc "${flags[@]}" Sources/{Spaces,Monitor,Switcher,ClickSwitching,DesktopAdder,Controller,Views,Pencils,Strips,GlassSelection,StripView,LiquidMetal}.swift Tests/UI/main.swift -o "$out"/ui-tests
    "$out"/ui-tests "$@"
fi
