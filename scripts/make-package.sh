#!/bin/bash
# 다른 Mac에 넘길 묶음을 만든다: dist/sulsul-<버전>.zip
#
# 안에 들어가는 것
#   - 소스 전체와 INSTALL.md (Xcode가 있으면 여기서 빌드해 설치)
#   - prebuilt/Sulsul.app (Xcode가 없을 때 바로 설치)
# 개인 사전과 설정은 넣지 않는다.
set -euo pipefail

cd "$(dirname "$0")/.."

scripts/build-app.sh >/dev/null
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/Sulsul.app/Contents/Info.plist)"
NAME="sulsul-$VERSION"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/$NAME"
rsync -a \
    --exclude '.build' --exclude 'build' --exclude 'dist' --exclude '.git' \
    --exclude '.swiftpm' --exclude '.DS_Store' \
    ./ "$STAGE/$NAME/"
mkdir -p "$STAGE/$NAME/prebuilt"
ditto build/Sulsul.app "$STAGE/$NAME/prebuilt/Sulsul.app"

mkdir -p dist
rm -f "dist/$NAME.zip"
# 맥 전용 부가 정보(확장 속성)를 빼고 압축한다. 넣으면 unzip 으로 풀 때 "._" 파일이 생겨
# 미리 빌드된 앱의 서명이 깨진다.
ditto -c -k --norsrc --noextattr --noacl --keepParent "$STAGE/$NAME" "dist/$NAME.zip"
echo "묶음 생성: dist/$NAME.zip"
