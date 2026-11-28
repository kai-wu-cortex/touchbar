#!/bin/bash
# Development-signed preview package. This script does not claim notarization.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
version="${TOUCH_BAR_LAB_VERSION:-1.1.0}"
build="${TOUCH_BAR_LAB_BUILD_NUMBER:-83}"
arch="$(uname -m)"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$build" =~ ^[0-9]+$ ]]; then
  echo "Invalid version or build number." >&2; exit 1
fi
# Restrict this check to release inputs; unrelated design drafts can remain local.
inputs=(src protocol script Resources/About Resources/Updates DesignAssets/AppIcon)
git diff --quiet HEAD -- "${inputs[@]}" || { echo "Commit release inputs first." >&2; exit 1; }
if [[ -n "$(git ls-files --others --exclude-standard -- "${inputs[@]}")" ]]; then
  echo "Untracked release inputs must be committed first." >&2; exit 1
fi
mkdir -p "$root/dist"
output="$root/dist/TouchBarLab-$version-build$build-preview-$arch.dmg"
if [[ -e "$output" ]]; then echo "Refusing to overwrite $output" >&2; exit 1; fi
app="$root/dist/app/Touch Bar Lab.app"
TOUCH_BAR_LAB_OUTPUT="$app" TOUCH_BAR_LAB_VERSION="$version" TOUCH_BAR_LAB_BUILD_NUMBER="$build" \
  "$root/script/build_and_run.sh" --build-only
/usr/bin/codesign --verify --deep --strict "$app"
stage="$(mktemp -d "$root/.build/dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
/usr/bin/ditto "$app" "$stage/Touch Bar Lab.app"
ln -s /Applications "$stage/Applications"
cat > "$stage/Install - 安装说明.txt" <<TEXT
Touch Bar Lab $version · build $build · $arch preview
Source revision: $(git rev-parse HEAD)
https://github.com/kai-wu-cortex/touchbar

将 Touch Bar Lab 拖到 Applications，再从“应用程序”打开。
此预览版使用 Apple Development 签名，未经 Apple 公证。
如 macOS 阻止打开，请先核对下载来源和 SHA-256，再按系统
“隐私与安全性”中针对该应用提供的“仍要打开”流程操作。
如果系统判定应用已损坏或有恶意内容，请停止安装并反馈。
不要关闭全局 Gatekeeper 或系统完整性保护。
首次操作原生按钮需按应用提示授予输入权限。
需要可用的 macOS DFR 服务；Liquid Glass 需要 macOS 26 或更新版本。
这个 arm64 预览包面向 Apple Silicon Mac，未验证 Intel Mac。

Drag Touch Bar Lab to Applications, then launch from Applications.
Apple Development signed; NOT notarized. Verify the download and SHA-256.
If macOS blocks it, use the app-specific Open Anyway flow offered in
System Settings > Privacy & Security. Do not bypass malware/damage warnings
or disable system-wide security protections. Input permission is required.
DFR service availability varies by OS/model. Liquid Glass needs macOS 26+.
The arm64 preview is for Apple Silicon Macs. Intel is not validated.
TEXT
/usr/bin/hdiutil create -volname "Touch Bar Lab $version" -srcfolder "$stage" -format UDZO \
  -imagekey zlib-level=9 -fs HFS+ "$output"
/usr/bin/hdiutil verify "$output"
(cd "$root/dist" && /usr/bin/shasum -a 256 "$(basename "$output")" > SHA256SUMS.txt)
printf '\nCreated %s\n' "$output"
