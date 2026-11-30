#!/bin/bash
# Resources/icon-source 의 그림으로 Resources/AppIcon.icns 를 다시 만든다.
# 그림이나 바탕색을 바꿨을 때만 실행하면 된다.
set -euo pipefail

cd "$(dirname "$0")/.."

SOURCE="Resources/icon-source/studio_microphone_color.svg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swift scripts/make-icon.swift "$SOURCE" "$WORK/icon-1024.png" "#3B4A6B" "#1B2236" 600

ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -z "$size" "$size" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$double" "$double" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
echo "아이콘 생성: Resources/AppIcon.icns"
