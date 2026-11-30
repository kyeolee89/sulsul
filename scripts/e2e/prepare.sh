#!/bin/bash
# 전체 경로 시험에 쓰는 도구와 합성 음성을 build/e2e 에 준비한다.
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="build/e2e"
mkdir -p "$OUT/Catcher.app/Contents/MacOS"

swiftc -O scripts/e2e/keytool.swift -o "$OUT/keytool"
swiftc -O scripts/e2e/frontapp.swift -o "$OUT/frontapp"
swiftc -O scripts/e2e/catcher.swift -o "$OUT/Catcher.app/Contents/MacOS/Catcher"
cat > "$OUT/Catcher.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.sulsul.TestCatcher</string>
<key>CFBundleName</key><string>SulsulTestCatcher</string>
<key>CFBundleExecutable</key><string>Catcher</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$OUT/Catcher.app" >/dev/null 2>&1
cp scripts/e2e/driver.py "$OUT/driver.py"

speak() { # 파일 이름, 문장, [말하기 속도]
    say -v Yuna ${3:+-r "$3"} -o "$OUT/$1.aiff" "$2"
}
speak c01 "네, 알겠습니다."
speak c02 "어, 그러니까 내일 회의는, 음, 세 시 아니 네 시로 옮기는 걸로 하자."
speak c03 "이번 스프린트에서는 대시보드 성능 개선을 먼저 하고, 그다음에 배포 파이프라인을 손보려고 합니다. 다른 의견 있으시면 오늘 퇴근 전까지 알려주세요." 185
speak c04 "오늘 서울 날씨 어때? 그리고 회의 자료 좀 보내줘."
speak c05 "울트라씽크로 지라 이슈 확인하고 디벨롭에 머지해줘."
speak c06 "회의는 다음 주 화요일 오후 두 시 반에 삼 층 회의실에서 합니다."
speak c07 "응답 시간이 삼십 퍼센트 줄었고, 평균 이백 밀리초 정도 나옵니다."
speak c08 "야, 이거 내일까지 못 끝낼 것 같아. 좀 도와줘." 200
speak c09 "어... 음..."
speak c10 "오르카에서 워크트리 하나 만들고, 클로드 코드로 깃허브 풀 리퀘스트 올려줘." 170
# 무음 2초
python3 - "$OUT/silence.wav" <<'PY'
import sys, wave
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(b"\x00\x00" * 32000)
PY
afconvert -f AIFF -d BEI16 "$OUT/silence.wav" "$OUT/c11.aiff"
cp "$OUT/c01.aiff" "$OUT/current.aiff"
echo "준비 완료: $OUT"
