#!/bin/bash
# 앱을 빌드해 조립한다.
#
#   scripts/build-app.sh             build/Sulsul.app 만 만든다
#   scripts/build-app.sh --run       빌드 후 build/Sulsul.app 을 실행(개발용)
#   scripts/build-app.sh --install   빌드 후 /Applications/Sulsul.app 으로 설치하고 실행
#
# 환경 변수
#   SIGN_IDENTITY  코드 서명에 쓸 인증서 이름. 지정하지 않으면 임시 서명("-")을 쓴다.
set -euo pipefail

cd "$(dirname "$0")/.."

BUNDLE_ID="dev.sulsul.Sulsul"
# 이름이 "말글(Malgeul)"이던 때의 설치 위치와 식별자. 그 판이 설치돼 있으면 지우고 새 판으로 바꾼다.
LEGACY_INSTALLED="/Applications/Malgeul.app"
LEGACY_BUNDLE_IDS="dev.mal.Mal dev.malgeul.Malgeul"
APP="build/Sulsul.app"
INSTALLED="/Applications/Sulsul.app"
IDENTITY="${SIGN_IDENTITY:--}"
MODE="${1:-}"

swift build -c release
BINARY="$(swift build -c release --show-bin-path)/Sulsul"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Sulsul"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 설정의 "사전·다듬기 동기화"가 실행한다. 명령줄에서 쓰는 것과 같은 스크립트다.
cp scripts/sync-dictionary.sh "$APP/Contents/Resources/sync-dictionary.sh"
# Finder와 Spotlight에 보이는 이름(술술)
cp -R Resources/ko.lproj "$APP/Contents/Resources/ko.lproj"

if [ "$IDENTITY" = "-" ]; then
    # 임시 서명은 빌드할 때마다 서명 해시가 달라져, 그대로 두면 다시 빌드할 때마다
    # 손쉬운 사용·마이크 권한을 새로 허용해야 한다. 권한이 앱 식별자를 기준으로
    # 기록되도록 서명 조건을 직접 지정한다.
    codesign --force --sign - --identifier "$BUNDLE_ID" \
        --requirements "=designated => identifier \"$BUNDLE_ID\"" "$APP"
else
    codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"
fi

echo "빌드 완료: $APP"

quit_running() {
    pkill -x Sulsul 2>/dev/null && sleep 0.7 || true
}

case "$MODE" in
    --run)
        quit_running
        open "$APP"
        echo "실행했습니다: $APP"
        ;;
    --install)
        # 같은 이름의 다른 앱을 덮어쓰지 않도록 식별자를 확인한다.
        if [ -e "$INSTALLED" ]; then
            EXISTING_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INSTALLED/Contents/Info.plist" 2>/dev/null || true)"
            if [ "$EXISTING_ID" != "$BUNDLE_ID" ]; then
                echo "오류: $INSTALLED 이 이미 있는데 이 앱이 아닙니다(식별자: ${EXISTING_ID:-알 수 없음}). 설치를 중단합니다." >&2
                exit 1
            fi
        fi
        quit_running
        # 예전 이름으로 설치된 판이 남아 있으면 지운다. 식별자가 그 판의 것일 때만 지운다.
        if [ -e "$LEGACY_INSTALLED" ]; then
            LEGACY_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$LEGACY_INSTALLED/Contents/Info.plist" 2>/dev/null || true)"
            case " $LEGACY_BUNDLE_IDS " in
                *" $LEGACY_ID "*)
                    pkill -x Malgeul 2>/dev/null && sleep 0.7 || true
                    # 그 판의 권한 기록도 되도록 지운다. 앱을 지운 뒤에는 시스템이 식별자를 찾지 못해 지울 수 없다.
                    tccutil reset All "$LEGACY_ID" >/dev/null 2>&1 || true
                    rm -rf "$LEGACY_INSTALLED"
                    echo "예전 이름의 앱을 지웠습니다: $LEGACY_INSTALLED"
                    ;;
            esac
        fi
        rm -rf "$INSTALLED"
        ditto "$APP" "$INSTALLED"
        # 같은 앱이 두 군데 있으면 Spotlight와 권한 목록에 둘 다 나타나므로 빌드 폴더의 사본은 지운다.
        rm -rf "$APP"
        open "$INSTALLED"
        echo "설치하고 실행했습니다: $INSTALLED"
        ;;
    "")
        ;;
    *)
        echo "알 수 없는 옵션: $MODE" >&2
        exit 2
        ;;
esac
