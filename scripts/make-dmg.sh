#!/bin/bash
# 다른 Mac에 설치할 수 있는 DMG를 만든다: dist/Sulsul-<버전>.dmg
# 안에는 앱, "응용 프로그램" 바로가기, 설치 안내만 들어간다. 개인 사전과 설정은 넣지 않는다.
set -euo pipefail

cd "$(dirname "$0")/.."

scripts/build-app.sh >/dev/null
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/Sulsul.app/Contents/Info.plist)"
OUT="dist/Sulsul-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ditto build/Sulsul.app "$STAGE/Sulsul.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/설치 안내.txt" <<'TXT'
술술 설치 안내

1. Sulsul.app 을 옆의 Applications(응용 프로그램) 폴더로 끌어다 놓습니다.

2. 처음 열 때 "확인되지 않은 개발자" 경고로 막히면 둘 중 하나를 합니다.
   - 시스템 설정 > 개인정보 보호 및 보안 > 아래쪽의 "그래도 열기"
   - 또는 터미널에서:  xattr -dr com.apple.quarantine /Applications/Sulsul.app

3. 실행하면 설정 창의 "권한" 탭이 열립니다. 마이크와 손쉬운 사용을 허용합니다.

4. 글을 쓸 곳에 커서를 두고 오른쪽 Option 을 한 번 눌러 말하고, 다시 한 번 눌러 끝냅니다.

필요한 것
- macOS 26 이상
- Claude Code 가 설치되어 있고 로그인되어 있어야 다듬기가 됩니다.  (터미널에서: claude auth login)
  또는 설정 > 일반 > 다듬는 방법에서 Claude API 키를 고르고 키를 넣습니다.
  둘 다 없으면 받아쓴 글이 다듬기 없이 그대로 들어갑니다.
- 기본 다듬기 모델은 Opus 입니다. 쓸 수 없는 계정이면 설정 > 일반 > 모델에서 Sonnet 으로 바꿉니다.
- 한국어 음성 모델은 처음 실행할 때 자동으로 받습니다.
TXT

mkdir -p dist
rm -f "$OUT"
hdiutil create -volname "술술" -srcfolder "$STAGE" -ov -format UDZO "$OUT" >/dev/null
echo "DMG 생성: $OUT"
