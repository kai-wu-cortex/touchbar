#!/bin/bash
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
work="$root/.build"
app="${TOUCH_BAR_LAB_OUTPUT:-$root/Touch Bar Lab.app}"
identifier="local.phosphor.TouchBarLab"
signing_identity="${TOUCH_BAR_LAB_SIGNING_IDENTITY:-}"
if [[ -z "$signing_identity" && -f "$root/.signing-identity" ]]; then
  signing_identity="$(<"$root/.signing-identity")"
fi
signing_identity="${signing_identity:-Apple Development}"
expected_requirement="${TOUCH_BAR_LAB_SIGNING_REQUIREMENT:-}"
if [[ -z "$expected_requirement" && -f "$root/.signing-requirement" ]]; then
  expected_requirement="$(<"$root/.signing-requirement")"
fi
build_number="${TOUCH_BAR_LAB_BUILD_NUMBER:-83}"
version="${TOUCH_BAR_LAB_VERSION:-1.1.0}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "TOUCH_BAR_LAB_VERSION must use major.minor.patch." >&2
  exit 1
fi
protocol="$root/protocol"
if [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
  echo "TOUCH_BAR_LAB_BUILD_NUMBER must be an integer." >&2
  exit 1
fi
bash "$root/script/fetch_sparkle.sh"
sparkle="$work/sparkle-download"
public_key="$(cat "$root/Resources/Updates/sparkle-public-key.txt")"
mkdir -p "$work"
stage="$(mktemp -d "$work/bundle.XXXXXX")"
trap 'rm -r "$stage"' EXIT
bundle="$stage/Touch Bar Lab.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cd "$root"
/usr/bin/ditto "$root/Resources/About" "$bundle/Contents/Resources/About"
bash "$root/script/build_app_icon.sh" "$root/DesignAssets/AppIcon/TouchBarLab.png" "$bundle/Contents/Resources/TouchBarLab.icns"
xcrun clang -mmacosx-version-min=13.0 -c "$protocol/touchbar_cast.c" -o "$work/touchbar_cast.o"
xcrun clang -mmacosx-version-min=13.0 -O2 -c src/CompactStrip.c -o "$work/CompactStrip.o"
xcrun clang -mmacosx-version-min=13.0 -I"$protocol" -fobjc-arc -Wno-deprecated-declarations -c src/DFRMirror.m -o "$work/DFRMirror.o"
xcrun swiftc -target "$(uname -m)-apple-macos13.0" -O -Xcc "-I$protocol" -import-objc-header src/DFRMirror.h \
  src/main.swift src/SettingsDashboard.swift src/AboutDashboard.swift src/SoftwareUpdate.swift src/UpdateRelease.swift src/DockLayout.swift src/DockSizePanel.swift src/VerticalSizePanel.swift src/WindowMotion.swift src/SideNotchGeometry.swift src/SideNotchHandle.swift src/SideNotchVisibility.swift src/SideNotchMorph.swift src/PassportUSBCast.swift "$work/DFRMirror.o" "$work/CompactStrip.o" "$work/touchbar_cast.o" \
  -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -framework AppKit -framework CoreGraphics -framework IOKit \
  -framework ImageIO -framework QuartzCore -framework SwiftUI -o "$work/TouchBarLab"
cp "$work/TouchBarLab" "$bundle/Contents/MacOS/TouchBarLab"
cat >"$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$identifier</string>
  <key>CFBundleName</key><string>Touch Bar Lab</string>
  <key>CFBundleDisplayName</key><string>Touch Bar Lab</string>
  <key>CFBundleExecutable</key><string>TouchBarLab</string>
  <key>CFBundleIconFile</key><string>TouchBarLab.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build_number</string>
  <key>TouchBarLabSourceRevision</key><string>$(git rev-parse HEAD)</string>
  <key>SUPublicEDKey</key><string>$public_key</string>
  <key>SUEnableAutomaticChecks</key><false/>
  <key>SUAllowsAutomaticUpdates</key><false/>
  <key>SUEnableSystemProfiling</key><false/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><false/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
designated_requirement() {
  /usr/bin/codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p'
}
if [[ -z "$expected_requirement" && -d "$app" ]]; then
  expected_requirement="$(designated_requirement "$app")"
fi
mkdir -p "$bundle/Contents/Frameworks"
/usr/bin/ditto "$sparkle/Sparkle.framework" "$bundle/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$bundle/Contents/Resources/Sparkle-LICENSE.txt"
# Sign nested code inside-out, preserving each helper's upstream entitlements.
framework="$bundle/Contents/Frameworks/Sparkle.framework"
for component in "$framework/Versions/B/XPCServices/Downloader.xpc" \
                 "$framework/Versions/B/XPCServices/Installer.xpc" \
                 "$framework/Versions/B/Updater.app" \
                 "$framework/Versions/B/Autoupdate" "$framework"; do
  /usr/bin/codesign --force --timestamp=none --preserve-metadata=entitlements \
    --sign "$signing_identity" "$component"
done
if ! /usr/bin/codesign --force --timestamp=none --sign "$signing_identity" "$bundle"; then
  echo "Set TOUCH_BAR_LAB_SIGNING_IDENTITY to an Apple Development signing identity." >&2
  exit 1
fi
/usr/bin/codesign --verify --deep --strict "$bundle"
actual_requirement="$(designated_requirement "$bundle")"
if [[ -z "$actual_requirement" || ( -n "$expected_requirement" && "$actual_requirement" != "$expected_requirement" ) ]]; then
  echo "The selected certificate would change the Touch Bar Lab authorization identity." >&2
  exit 1
fi
/usr/bin/ditto "$bundle" "$app"
/usr/bin/codesign --verify --strict -R="$actual_requirement" "$app"
if [[ "${1:-}" == --build-only ]]; then exit 0; fi
if [[ "${1:-}" == --mirror ]]; then
  /usr/bin/open "$app" --args --mirror
else
  /usr/bin/open "$app"
fi
