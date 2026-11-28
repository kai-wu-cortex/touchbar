#!/bin/bash
# Pinned upstream binary; never execute an unverified download.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
work="$root/.build/sparkle-download"
version=2.10.1
hash=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
archive="$work/Sparkle-$version.tar.xz"
mkdir -p "$work"
if [[ ! -f "$archive" ]] || [[ "$(shasum -a 256 "$archive" | awk '{print $1}')" != "$hash" ]]; then
  curl -fL --retry 2 --connect-timeout 15 --max-time 180 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive.part"
  printf '%s  %s\n' "$hash" "$archive.part" | shasum -a 256 -c -
  mv "$archive.part" "$archive"
fi
if [[ ! -f "$work/.verified-$hash" ]]; then
  tar -xJf "$archive" -C "$work"
  codesign --verify --deep --strict "$work/Sparkle.framework"
  touch "$work/.verified-$hash"
fi
