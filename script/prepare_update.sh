#!/bin/bash
# Generate a signed, architecture-specific feed. Publishing remains an explicit step.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: $0 package.dmg v1.1.0-beta.2 [release-notes.md]" >&2; exit 1
fi
dmg="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
tag="$2"
if [[ ! -f "$dmg" || "$dmg" != *.dmg || ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?$ ]]; then
  echo "Expected an existing DMG and a version tag." >&2; exit 1
fi
bash "$root/script/fetch_sparkle.sh"
key="$root/Resources/Updates/sparkle-public-key.txt"
actual_key="$("$root/.build/sparkle-download/bin/generate_keys" --account local.phosphor.TouchBarLab -p)"
[[ "$actual_key" == "$(cat "$key")" ]] || { echo "Keychain signing key does not match the app public key." >&2; exit 1; }
work="$(mktemp -d "$root/.build/ota-package.XXXXXX")"
mounted=false
cleanup() {
  if $mounted; then hdiutil detach "$work/mount" -quiet || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$work/mount" "$work/archives"
hdiutil verify "$dmg"
hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$work/mount" -quiet
mounted=true
app="$work/mount/Touch Bar Lab.app"
codesign --verify --deep --strict "$app"
if [[ -f "$root/.signing-requirement" ]]; then
  codesign --verify --strict -R="$(cat "$root/.signing-requirement")" "$app"
fi
arch="$(python3 - "$app" "$key" <<'PY'
import pathlib, plistlib, subprocess, sys
app = pathlib.Path(sys.argv[1])
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
assert info['CFBundleIdentifier'] == 'local.phosphor.TouchBarLab', 'Unexpected app identifier'
assert info['SUPublicEDKey'] == pathlib.Path(sys.argv[2]).read_text().strip(), 'Missing or wrong OTA public key'
assert info['SUVerifyUpdateBeforeExtraction'] is True
assert info['CFBundleVersion'].isdigit()
arch = subprocess.check_output(['lipo', '-archs', str(app / 'Contents/MacOS/TouchBarLab')], text=True).strip()
assert arch in ('arm64', 'x86_64'), 'Publish separately validated architecture packages'
print(arch)
PY
)"
hdiutil detach "$work/mount" -quiet
mounted=false
name="$(basename -- "$dmg")"
cp "$dmg" "$work/archives/$name"
if [[ $# == 3 ]]; then
  cp "$3" "$work/archives/${name%.dmg}.md"
else
  printf 'Touch Bar Lab 软件更新。安装后应用将重新启动。\n当前预览包未经 Apple 公证。\n' > "$work/archives/${name%.dmg}.txt"
fi
output="$(dirname -- "$dmg")/updates-$tag"
[[ ! -e "$output" ]] || { echo "Refusing to overwrite $output" >&2; exit 1; }
"$root/.build/sparkle-download/bin/generate_appcast" --account local.phosphor.TouchBarLab \
  --download-url-prefix "https://github.com/kai-wu-cortex/touchbar/releases/download/$tag/" \
  --link "https://github.com/kai-wu-cortex/touchbar/releases/tag/$tag" \
  --embed-release-notes --maximum-deltas 0 \
  -o "$work/archives/appcast-$arch.xml" "$work/archives"
mkdir -p "$output"
cp "$work/archives/appcast-$arch.xml" "$output/"
(cd "$(dirname -- "$dmg")" && shasum -a 256 "$name") > "$output/SHA256SUMS.txt"
printf '\nAttach this feed and the unchanged DMG to %s:\n%s\n' "$tag" "$output/appcast-$arch.xml"
