#!/bin/bash
# Package the selected artwork into all macOS icon representations before signing.
set -euo pipefail
source_image="${1:?Usage: build_app_icon.sh source.png destination.icns}"
destination="${2:?Usage: build_app_icon.sh source.png destination.icns}"
icon_work="$(mktemp -d "${TMPDIR:-/tmp}/touchbar-icon.XXXXXX")"
trap 'rm -rf "$icon_work"' EXIT
iconset="$icon_work/TouchBarLab.iconset"
mkdir -p "$iconset" "$(dirname "$destination")"
for points in 16 32 128 256 512; do
  /usr/bin/sips -z "$points" "$points" "$source_image" --out "$iconset/icon_${points}x${points}.png" >/dev/null
  pixels=$((points * 2))
  /usr/bin/sips -z "$pixels" "$pixels" "$source_image" --out "$iconset/icon_${points}x${points}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$iconset" -o "$destination"
