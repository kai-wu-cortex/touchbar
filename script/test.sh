#!/bin/bash
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
work="$root/.build/host-tests"
mkdir -p "$work"
xcrun clang -std=c11 -Wall -Wextra -Werror -Iprotocol tests/test_touchbar_cast.c protocol/touchbar_cast.c -o "$work/protocol"
"$work/protocol"
xcrun clang -std=c11 -Wall -Wextra -Werror -Isrc tests/test_compact_strip.c src/CompactStrip.c -o "$work/compact"
"$work/compact"
xcrun swiftc src/DockLayout.swift tests/test_dock_layout.swift -o "$work/dock"
"$work/dock"
xcrun swiftc src/SideNotchVisibility.swift tests/test_side_notch_visibility.swift -o "$work/visibility"
"$work/visibility"
xcrun swiftc src/SideNotchGeometry.swift tests/test_side_notch.swift -o "$work/geometry"
"$work/geometry"
for test in window_motion notch_slide notch_morph; do
  xcrun swiftc src/SideNotchGeometry.swift src/SideNotchMorph.swift src/WindowMotion.swift "tests/test_$test.swift" -o "$work/$test"
  "$work/$test"
done
xcrun clang -Isrc -Iprotocol -fobjc-arc -Wno-deprecated-declarations -c src/DFRMirror.m -o "$work/DFRMirror.o"
xcrun clang -Isrc -c src/CompactStrip.c -o "$work/CompactStrip.o"
xcrun clang -Iprotocol -c protocol/touchbar_cast.c -o "$work/touchbar_cast.o"
xcrun clang -Isrc -Iprotocol -fobjc-arc tests/test_vertical_capture.m "$work/DFRMirror.o" "$work/CompactStrip.o" "$work/touchbar_cast.o" \
  -framework AppKit -framework CoreGraphics -framework QuartzCore -framework ImageIO -framework IOKit -o "$work/vertical"
"$work/vertical"
xcrun swiftc src/UpdateRelease.swift tests/test_update_release.swift -o "$work/update-release"
"$work/update-release"
printf '\nPASS: 10 host test suites\n'
