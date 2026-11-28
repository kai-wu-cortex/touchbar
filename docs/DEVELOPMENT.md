# Development

[Project overview](../README.md) · [English overview](../README.en.md)

Use Xcode with the macOS 26 SDK or later and an Apple Development signing identity.
Build the Mac app with `./script/build_and_run.sh --build-only`.

## Host checks

Run from the repository root. These exercise protocol, compaction, layout and
geometry calculations; they do not establish sustained device frame rates.


```sh
mkdir -p .build
cc -std=c11 -Wall -Wextra -Werror -Iprotocol \
  tests/test_touchbar_cast.c protocol/touchbar_cast.c -o .build/test_touchbar_cast
.build/test_touchbar_cast
cc -std=c11 -Wall -Wextra -Werror -Isrc \
  tests/test_compact_strip.c src/CompactStrip.c -o .build/test_compact_strip
.build/test_compact_strip
xcrun swiftc src/DockLayout.swift tests/test_dock_layout.swift -o .build/test_dock_layout
.build/test_dock_layout
xcrun swiftc src/WindowMotion.swift tests/test_window_motion.swift -o .build/test_window_motion
.build/test_window_motion
xcrun swiftc src/SideNotchGeometry.swift tests/test_side_notch.swift -o .build/test_side_notch
.build/test_side_notch
```

## Manual validation

Check native clicks and slider drags, horizontal and vertical layouts, both Dock
windows, both notch edges and Reduce Motion. For USB work, test the receiver
firmware separately, including touch mapping and acknowledged frame updates.
Do not treat a successful desktop build as a flashed-device test.

## Documentation and assets

The public README describes the committed main branch. Keep unreleased local
features explicitly separated from published behavior. Do not claim universal
DFR compatibility or guaranteed frame rates.

The video cover is an AI-generated illustration, not a screenshot. Product logos
are project-provided assets: AirSIM's Icon Composer export and RemotePilot's
application icon. Public contact URLs are author-supplied.
