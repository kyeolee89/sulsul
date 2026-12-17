#!/bin/bash
# 다른 Mac에 넘길 묶음을 만든다: dist/sulsul-<버전>.zip
#
# 안에 들어가는 것
#   - 소스 전체와 INSTALL.md (Xcode가 있으면 여기서 빌드해 설치)
#   - prebuilt/Sulsul.app (Xcode가 없을 때 바로 설치)
# 개인 사전과 설정은 넣지 않는다. 소스는 git 이 추적하는 파일만 담는다. 폴더를 통째로 담으면
# .wrangler(Cloudflare 작업 캐시) 같은 이 Mac만의 파일이 공개 묶음에 섞인다.
set -euo pipefail

cd "$(dirname "$0")/.."

scripts/build-app.sh >/dev/null
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/Sulsul.app/Contents/Info.plist)"
NAME="sulsul-$VERSION"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/$NAME"
git ls-files -z | rsync -a --from0 --files-from=- ./ "$STAGE/$NAME/"
mkdir -p "$STAGE/$NAME/prebuilt"
ditto build/Sulsul.app "$STAGE/$NAME/prebuilt/Sulsul.app"

mkdir -p dist
rm -f "dist/$NAME.zip"
# 맥 전용 부가 정보(확장 속성)를 빼고 압축한다. 넣으면 unzip 으로 풀 때 "._" 파일이 생겨
# 미리 빌드된 앱의 서명이 깨진다.
ditto -c -k --norsrc --noextattr --noacl --keepParent "$STAGE/$NAME" "dist/$NAME.zip"
echo "묶음 생성: dist/$NAME.zip"
