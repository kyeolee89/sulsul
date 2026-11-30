# 술술 설치 가이드

이 폴더에서 술술을 설치하는 순서입니다. Claude Code에게 맡길 때는 이 폴더를 열고 **"INSTALL.md대로 술술을 설치해 줘"** 라고 하면 됩니다. 사람이 직접 따라 해도 됩니다.

술술은 단축키를 누르고 말하면 받아쓴 글을 다듬어 커서 위치에 넣어 주는 맥용 메뉴바 앱입니다. 받아쓰기는 Mac 안에서 처리하고(Apple SpeechAnalyzer), 다듬기는 이 Mac에 설치된 Claude Code를 불러서 합니다. API 키는 쓰지 않습니다.

## 설치를 맡은 Claude에게

- 1번부터 순서대로 진행하고, 각 단계의 **확인**이 맞을 때만 다음으로 넘어갑니다.
- 권한 허용과 로그인은 사용자만 할 수 있습니다. 무엇을 눌러야 하는지 알려 주고 기다립니다. 대신 하려고 화면을 조작하지 않습니다.
- 이 폴더, `/Applications/Sulsul.app`, 술술의 설정(`dev.sulsul.Sulsul`)과 사전 말고는 바꾸지 않습니다. 다른 앱의 설정은 건드리지 않습니다.
- 이미 술술이 떠 있는 Mac에서는 받아쓰기가 진행 중일 수 있으니, 앱을 끄기 전에 사용자에게 알립니다.
- 1~6번이 설치입니다. 6번까지 끝나면 7번(사용 기록으로 개인 사전 만들기)을 할지 사용자에게 반드시 물어보고, 동의하면 이어서 진행합니다. 묻지 않고 건너뛰거나, 동의 없이 기록을 읽지 않습니다.
- 끝나면 맨 아래 **설치 결과 보고** 항목을 채워 알려 줍니다.

## 0.1.0에서 올리는 경우

0.1.0은 이름이 "말글(Malgeul)"이었습니다. 그 뒤로 이름이 술술(Sulsul)로, 앱 식별자가 `dev.mal.Mal`에서 `dev.sulsul.Sulsul`로, 사전 파일이 JSON에서 CSV로 바뀌었습니다.

- 설정, 사전, 최근 결과, 로그는 새 판을 처음 띄울 때 새 자리로 자동으로 옮겨집니다.
- 2-가(`scripts/build-app.sh --install`)는 옛 앱(`/Applications/Malgeul.app`)과 그 권한 기록을 지우고 새 앱을 설치합니다.
- 2-나로 설치할 때는 옛 앱의 식별자가 `dev.mal.Mal`인지 확인한 뒤 직접 지웁니다. 권한 기록은 앱을 지우기 **전에** 지워야 합니다. 지운 뒤에는 시스템이 식별자를 찾지 못해 명령이 실패합니다.

```sh
pkill -x Malgeul; tccutil reset All dev.mal.Mal; rm -rf /Applications/Malgeul.app
```

- 권한은 시스템이 식별자별로 기억하므로 3번(권한 허용)을 한 번 다시 해야 합니다. "로그인할 때 실행"을 켜 두었다면 새 판에서 다시 켭니다.
- 시스템 설정의 손쉬운 사용·마이크 목록에 옛 항목(Malgeul)이 남아 있으면, 그 항목을 고르고 − 를 눌러 지웁니다.

## 1. 사전 확인

```sh
sw_vers -productVersion    # 26.0 이상이어야 합니다
uname -m                   # arm64 (Apple Silicon)
command -v claude && claude --version
swift --version            # 나오면 2-가, 안 나오면 2-나로 설치합니다
ls -d /Applications/Sulsul.app 2>/dev/null   # 이미 설치돼 있는지
```

- macOS가 26보다 낮으면 설치할 수 없습니다. 여기서 멈추고 알립니다.
- `claude`가 없으면 받아쓰기는 되지만 다듬기가 되지 않습니다. Claude Code를 먼저 설치하도록 안내합니다.

## 2. 설치

### 2-가. 소스에서 빌드해 설치 (Xcode가 있을 때, 권장)

```sh
swift test                        # 선택. 전부 통과해야 합니다
scripts/build-app.sh --install    # 빌드 → /Applications/Sulsul.app 설치 → 실행
```

같은 자리에 술술이 이미 있으면 새 빌드로 바꿉니다. 다른 앱이 그 이름을 쓰고 있으면 스크립트가 멈춥니다.

### 2-나. 미리 빌드된 앱으로 설치 (Xcode가 없을 때)

압축 파일로 받았다면 `prebuilt/Sulsul.app`이 들어 있습니다. 저장소를 내려받은 경우에는 [저장소의 Releases](https://github.com/kyeolee89/sulsul/releases)에서 `sulsul-<버전>.zip`을 받아 그 안의 `prebuilt` 폴더를 씁니다. 터미널에서는 아래처럼 받아 이 폴더에 `prebuilt`를 풀어 둡니다(GitHub CLI 로그인 필요).

```sh
gh release download -R kyeolee89/sulsul --pattern 'sulsul-*.zip' --dir "$TMPDIR" --clobber
ditto -x -k "$TMPDIR"/sulsul-*.zip "$TMPDIR/sulsul-release"
ditto "$TMPDIR"/sulsul-release/sulsul-*/prebuilt prebuilt
rm -rf "$TMPDIR"/sulsul-*.zip "$TMPDIR/sulsul-release"
```

그 자리에 이미 앱이 있으면 술술인지 먼저 확인합니다. 아래 명령이 `dev.sulsul.Sulsul`을 내지 않으면 지우지 말고 사용자에게 묻습니다.

```sh
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' /Applications/Sulsul.app/Contents/Info.plist
```

```sh
pkill -x Sulsul 2>/dev/null; sleep 1
rm -rf /Applications/Sulsul.app
ditto prebuilt/Sulsul.app /Applications/Sulsul.app
xattr -dr com.apple.quarantine /Applications/Sulsul.app   # "확인되지 않은 개발자" 경고 방지
open /Applications/Sulsul.app
```

### 확인

```sh
pgrep -x Sulsul                                  # 프로세스 번호가 나옵니다
tail -5 ~/Library/Logs/Sulsul/sulsul.log        # "술술 시작 (...)" 줄이 있습니다
codesign --verify --strict /Applications/Sulsul.app && echo 서명 정상
```

첫 실행 때 한국어 음성 모델을 내려받을 수 있습니다. 로그에 "음성 모델 준비 완료"가 나올 때까지 기다립니다(네트워크 필요, 보통 1분 안쪽).

## 3. 권한 허용 (사용자가 직접)

실행하면 "술술 설정" 창의 **권한** 탭이 열립니다. 사용자에게 아래 두 가지를 부탁합니다.

1. **마이크**: "허용 요청"을 누르고 시스템 창에서 허용
2. **손쉬운 사용**: "설정 열기"를 누르고, 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 Sulsul(술술)을 켬

### 확인

```sh
grep "단축키 감시 시작" ~/Library/Logs/Sulsul/sulsul.log | tail -1
```

"단축키 감시 시작: rightOption, toggle" 줄이 나오면 손쉬운 사용이 허용된 것입니다. 허용했는데도 줄이 안 나오면 앱을 다시 띄웁니다.

```sh
pkill -x Sulsul; sleep 1; open /Applications/Sulsul.app
sleep 4; tail -3 ~/Library/Logs/Sulsul/sulsul.log   # "술술 시작 (손쉬운 사용: 허용, 마이크: 허용)"
```

## 4. 다듬기 확인

마이크 없이 다듬기 경로만 실제로 돌려 봅니다. 옵션을 주지 않으면 앱에 저장된 설정(기본 모델 Opus)을 씁니다. `--no-hedge`는 주 모델만 쓰고, 느리더라도 답을 끝까지(30초) 기다리라는 뜻입니다.

```sh
/Applications/Sulsul.app/Contents/MacOS/Sulsul --selftest polish \
  "어 그러니까 내일 회의는 음 세 시 아니 네 시로 옮기자" --no-hedge
```

### 확인

출력 JSON에 `"polish_error"`가 없고 `"final"`이 `"내일 회의는 4시로 옮기자."`처럼 다듬어져 있으면 정상입니다. `"polish_model"`은 쓴 모델, `"polish_ms"`는 걸린 시간입니다.

### 오류가 나오면

| `polish_error` | 조치 |
|---|---|
| Claude 로그인이 만료되었습니다 | 아래 "로그인 프로필" 참고 |
| Claude Code를 찾지 못했습니다 | `command -v claude`로 위치를 확인합니다. `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`에 없으면 그중 한 곳에 연결합니다 |
| 다듬기에 실패했습니다 (`polish_error_detail`이 모델을 쓸 수 없다는 내용) | 이 계정에서 Opus를 못 쓰는 것입니다. 명령에 `--model sonnet`을 넣어 다시 확인하고, 되면 `defaults write dev.sulsul.Sulsul model -string sonnet` 후 앱을 다시 띄웁니다 |
| 다듬기 시간이 초과되었습니다 | 일시적으로 느린 것일 수 있습니다. 한두 번 다시 해 봅니다 |
| Claude 사용 한도에 도달했습니다 | 구독 플랜의 한도입니다. `polish_error_detail`에 풀리는 시각이 나옵니다. 설치는 된 것이니 다음 단계로 넘어가고, 한도가 풀린 뒤 다시 확인합니다 |

**어느 Claude 계정으로 다듬을지.** 처음에는 Claude Code의 기본 로그인(`~/.claude`)을 씁니다. 아래 명령은 이 Mac에서 찾은 로그인과 지금 고른 것을 보여 줍니다. Orca로 여러 Claude 계정을 쓰는 Mac이라면 그 계정들도 나옵니다.

```sh
/Applications/Sulsul.app/Contents/MacOS/Sulsul --selftest logins
```

- 로그인이 하나도 없거나 만료됐으면 사용자에게 터미널에서 `claude auth login`을 부탁합니다.
- 여러 개가 나오면 어느 계정을 쓸지 사용자에게 묻습니다. 고른 계정의 `directory` 값으로 먼저 확인하고(위 다듬기 명령에 `--config-dir "<directory>"`를 더함), 성공하면 아래로 저장한 뒤 앱을 다시 띄웁니다. 사용자가 메뉴바 아이콘 > "Claude 계정"에서 직접 골라도 됩니다.

```sh
defaults write dev.sulsul.Sulsul claudeConfigDirectory -string "<directory>"
pkill -x Sulsul; sleep 1; open /Applications/Sulsul.app
```

- "한도에 걸리면 다른 계정으로 자동 전환"은 받아쓴 글이 다른 계정을 거쳐 전송되는 일이므로, 사용자가 원한다고 할 때만 켭니다(`defaults write dev.sulsul.Sulsul claudeAccountFallback -bool true`).

## 5. 받아쓰기 확인 (선택)

```sh
say -v Yuna -o "$TMPDIR/sulsul-test.aiff" "안녕하세요. 술술 설치를 확인하고 있습니다."
/Applications/Sulsul.app/Contents/MacOS/Sulsul --selftest transcribe "$TMPDIR/sulsul-test.aiff"
```

`"text"`에 말한 문장이 나오면 정상입니다. `"audio_seconds"`가 1초도 안 되면 Yuna 음성이 없는 Mac이니 이 단계는 건너뜁니다.

## 6. 써 보기 (사용자가 직접)

1. 글을 쓸 곳에 커서를 둡니다.
2. **오른쪽 Option**을 한 번 눌렀다 떼고 말합니다. 화면 아래에 받아쓰는 글자가 보입니다.
3. 다시 한 번 눌렀다 떼면 1~3초 뒤 다듬은 글이 들어갑니다. Esc는 취소입니다.

단축키가 반응하지 않으면 다른 앱이 그 키를 가로채는지 봅니다(README의 "설정" 참고). 단축키와 동작 방식은 메뉴바 아이콘 > 설정에서 바꿉니다.

Mac을 켤 때 술술이 함께 뜨게 하려면 설정의 "로그인할 때 술술 실행"을 켭니다. 사용자가 원하면 아래 명령으로 대신 켜 줄 수 있습니다.

```sh
/Applications/Sulsul.app/Contents/MacOS/Sulsul --selftest login-item on
```

## 7. 사용 기록으로 개인 사전 만들기 (권장, 사용자 동의 후)

받아쓰기는 고유명사와 영어 용어를 자주 틀립니다. "깃허브"가 "기터부"로 받아써지는 식입니다. 개인 사전에 자주 쓰는 용어를 넣어 두면 그 표기로 고쳐 줍니다. 사용자가 그동안 Claude Code에 입력한 기록에서 자주 쓴 용어를 뽑으면 사전의 첫 판을 바로 만들 수 있습니다.

사전은 CSV 파일 하나(`~/Library/Application Support/Sulsul/dictionary.csv`)입니다. 한 줄이 한 항목이고, 첫 칸이 **표기**, 둘째 칸이 **잘못 받아 적히는 말**입니다. 여러 개면 `|`로 나눕니다. 받아쓸 때마다 다시 읽으므로 고치면 바로 반영됩니다.

처음 설치하면 예시 항목 3개만 들어 있습니다. 다른 사람이 쓰던 사전 파일을 받았다면 이 절차 대신 그 파일을 위 자리에 두면 됩니다.

### 7-0. 먼저 동의를 받습니다

입력 기록은 사용자의 사적인 자료입니다. 읽기 전에 이렇게 묻고, 동의할 때만 진행합니다.

> 그동안 Claude Code에 입력하신 기록에서 자주 쓰신 용어를 뽑아 술술의 개인 사전을 만들어 드릴까요? 기록은 이 Mac 안에서만 읽고, 사전에는 용어만 들어갑니다.

### 7-1. 후보 뽑기

```sh
python3 scripts/suggest-dictionary.py --days 45
```

영문으로 쓴 용어, 대문자로 시작하는 여러 낱말, 한글로 쓴 낱말이 쓴 횟수와 세션 수와 함께 나옵니다. 입력했던 문장은 나오지 않습니다.

- **기록 파일을 직접 열거나 출력하지 않습니다.** 붙여 넣은 키·토큰이 평문으로 섞여 있는 경우가 흔합니다. 스크립트는 그런 문자열을 걸러 낸 뒤 집계합니다.
- 그래도 키로 보이는 문자열이 눈에 띄면 다시 적지 말고, 기록에 그런 값이 남아 있다는 사실만 사용자에게 알립니다.
- 기록이 적으면 `--days 90`으로 늘립니다.

### 7-2. 사전에 넣을 것 고르기

두 개 이상의 세션에서 되풀이해 쓴 용어만 봅니다. 용어마다 **말로는 어떻게 발음하는지** 떠올린 뒤 아래 기준으로 나눕니다.

| 종류 | 예 | 처리 |
|---|---|---|
| 낱말처럼 읽는 제품·도구·서비스 이름 | GitHub(깃허브), Playwright(플레이라이트) | 사전에 넣고 둘째 칸에 한글 발음을 적습니다 |
| 한글 발음이 흔한 낱말과 같은 이름 | Jira(지라), FHIR(파이어) | 둘째 칸을 비우고 표기만 넣습니다. Claude가 문맥으로 고칩니다 |
| 한 글자씩 읽는 약어 | LLM, API, PR, OCR | 대부분 인식기가 스스로 영문으로 적습니다. 7-3에서 한글로 남는 것만 넣습니다 |
| 사용자가 한글로 쓰는 외래어 | 워크트리, 대시보드 | 보통은 넣지 않습니다. 영문으로 바뀌면 곤란한 것만 표기로 넣어 한글로 고정합니다 |
| 문맥에 따라 표기가 달라지는 말, 일정한 꼴 | 환경 이름(dev, stage), 이슈 번호 | 사전이 아니라 스타일 지시에 규칙으로 적습니다(7-6) |
| 사람 이름, 팀 이름 | | 사용자에게 넣을지 물어봅니다 |

사용자가 영문과 한글 중 어느 쪽으로 쓰는지는 목록의 횟수로 판단합니다. 같은 말을 영문으로 더 자주 썼으면 영문이 표기입니다.

### 7-3. 인식기가 실제로 어떻게 받아쓰는지 확인

한글 발음을 문장에 넣어 음성으로 합성하고, 술술의 인식기에 돌려 봅니다. 한 문장에 용어 서너 개씩 넣으면 됩니다.

```sh
say -v Yuna -o "$TMPDIR/sulsul-term.aiff" "깃허브에 올리고 플레이라이트로 확인한 다음 엘엘엠 결과를 봐 줘"
/Applications/Sulsul.app/Contents/MacOS/Sulsul --selftest transcribe "$TMPDIR/sulsul-term.aiff"
```

`"text"`를 보고 판단합니다.

- 영문으로 맞게 나온 용어는 사전에 넣을 필요가 없습니다.
- 한글 발음 그대로 나온 용어는 그 발음을 둘째 칸에 넣습니다.
- 다른 말로 틀리게 나온 용어("기터부")는 그 형태도 둘째 칸에 넣습니다.

합성 음성은 사람 목소리와 다르게 받아써질 수 있습니다. 여기서 만든 것은 첫 판이고, 실제로 쓰면서 틀리는 말을 더해 가면 됩니다. Yuna 음성이 없는 Mac에서는 이 단계를 건너뛰고 표준 한글 표기만 둘째 칸에 넣습니다.

### 7-4. 잘못 받아 적히는 말을 정하는 기준

둘째 칸에 적은 말은 무조건 표기로 바뀝니다. 그래서 다른 뜻으로도 쓰이는 말은 넣으면 안 됩니다.

- 흔한 낱말과 소리가 같으면 넣지 않습니다. "지라", "파이어", "미니", "스테이지" 같은 것들입니다.
- 두 글자 이하는 특히 조심합니다.
- 치환은 단어가 시작되는 자리에서만 일어나고, 뒤에는 조사나 "하다" 꼴만 붙을 수 있습니다. "워크스"를 넣어도 "워크스페이스"는 바뀌지 않습니다.
- 띄어쓰기 차이는 무시되므로 "깃 허브"와 "깃허브"를 둘 다 적을 필요는 없습니다.

### 7-5. 초안을 만들어 엉뚱한 곳이 바뀌지 않는지 확인

초안을 임시 파일로 만듭니다. 이미 사전에 있는 항목은 그대로 두고 새 항목을 더합니다.

```sh
DICT="$HOME/Library/Application Support/Sulsul/dictionary.csv"
DRAFT="$TMPDIR/sulsul-dictionary-draft.csv"
cat "$DICT"     # 지금 사전. 이 항목들을 초안에 그대로 옮깁니다
```

형식은 이렇습니다. 첫 줄은 머리글이고, 둘째 칸은 비워 둘 수 있습니다. 쉼표가 들어가는 표기는 큰따옴표로 감쌉니다.

```csv
표기,잘못 받아 적히는 말
GitHub,깃허브|깃헙|기터부
Jira,
```

사용자가 평소 쓴 문장에 초안을 적용해 무엇이 바뀌는지 봅니다.

```sh
python3 scripts/suggest-dictionary.py --dump-prompts "$TMPDIR/sulsul-prompts.json" >/dev/null
/Applications/Sulsul.app/Contents/MacOS/Sulsul --selftest replace "$TMPDIR/sulsul-prompts.json" --dictionary "$DRAFT"
rm "$TMPDIR/sulsul-prompts.json"
```

`"counts"`에 "바뀐 말 → 표기"별 횟수가, `"samples"`에 앞뒤 문맥이 나옵니다. 의도하지 않은 말이 바뀌었으면 그 말을 둘째 칸에서 빼고 다시 돌립니다. 정리한 문장 파일은 확인이 끝나면 바로 지웁니다.

### 7-6. 스타일 지시 (필요할 때만)

낱말 하나로 정할 수 없는 규칙은 스타일 지시에 적습니다. 기본값에는 누구에게나 맞는 규칙(제품 이름은 원어로, 우리말로 굳은 외래어는 한글로, 코드에 쓰이는 이름은 코드 그대로, 할 일 목록의 말투)이 이미 들어 있으니, 그 사용자에게만 맞는 것을 더합니다. 예를 들면 이런 것들입니다.

- 하는 일을 한 줄로 알려 둔다: 대화는 주로 개발과 서비스 운영 업무다.
- 배포 환경 이름은 이 목록대로 쓴다: dev, stage, main.
- "프로젝트 이름 뒤에 번호"를 말하면 이슈 키로 적는다: ABC-1234.

지금 값을 확인하고(아무것도 안 나오면 기본값을 쓰는 중입니다), 사용자가 동의한 문장을 줄마다 하나씩 넣습니다. 기본값 네 줄은 유지하고 그 뒤에 더합니다. 기본값은 `Sources/SulsulCore/PromptBuilder.swift`의 `defaultStyleInstructions`와 같습니다.

```sh
defaults read dev.sulsul.Sulsul styleInstructions 2>/dev/null

defaults write dev.sulsul.Sulsul styleInstructions -string "영문 고유명사와 기술 용어가 한글로 음차되어 있으면 통용되는 원어 표기로 쓴다. (예: 깃허브 → GitHub, 슬랙 → Slack)
원어로 바꾸는 것은 제품·서비스·도구 이름 같은 고유명사에 한한다. 우리말 문장 속에서 동작이나 일반 개념을 나타내며 굳어 쓰이는 외래어는 한글 그대로 둔다.
브랜치, 배포 환경, 명령어, 파일 이름처럼 코드에 쓰이는 이름은 코드에 적는 그대로 쓴다.
할 일을 번호 목록으로 나눌 때 각 항목은 '~하기' 꼴로 짧게 끝내고 '~해 주기'처럼 쓰지 않는다. 목록 앞뒤에 남는 말은 어색하게 끊기지 않는 문장으로 다듬는다.
(여기에 사용자와 정한 규칙을 한 줄씩)"
pkill -x Sulsul; sleep 1; open /Applications/Sulsul.app    # 스타일 지시는 앱을 다시 띄워야 적용됩니다
```

### 7-7. 사용자에게 보여 주고 확정

초안을 표로 보여 줍니다. 표기, 잘못 받아 적히는 말, 넣은 근거(쓴 횟수)를 적고, 뺄 것과 더할 것을 묻습니다. 스타일 지시를 제안했다면 함께 보여 줍니다.

확정되면 기존 사전을 남겨 두고 저장합니다. 사전은 받아쓸 때마다 다시 읽으므로 앱을 다시 띄울 필요가 없습니다.

```sh
[ -f "$DICT" ] && cp "$DICT" "${DICT%.csv}.backup.csv"
cp "$DRAFT" "$DICT" && rm "$DRAFT"
```

### 7-8. 결과 확인

용어의 한글 발음이 들어간 문장 두세 개를 다듬어 봅니다.

```sh
/Applications/Sulsul.app/Contents/MacOS/Sulsul --selftest polish "깃허브에 올리고 지라 이슈에 링크 남겨 줘"
```

`"final"`에 사전의 표기가 나오면 됩니다.

### 7-9. 그 뒤로

- 쓰다가 틀리는 말이 나오면 메뉴바 아이콘 > "사전 편집…"에서 더합니다. Claude Code에게 "술술 사전에 ○○ 추가해 줘"라고 해도 됩니다. 사전 파일 끝에 한 줄을 더하면 되고, 다음 받아쓰기부터 반영됩니다.
- 받아쓴 글의 표기가 이상해 보여도 사전 항목을 빼거나 바꾸기 전에 사용자에게 먼저 묻습니다. 그 표기가 사용자가 의도한 것일 수 있습니다.

## 설치 결과 보고

설치를 마치면 아래를 채워 사용자에게 알려 줍니다.

- macOS 버전과 설치 방식(2-가 / 2-나)
- 테스트 결과(2-가에서 `swift test`를 돌렸다면)
- 앱 실행 여부와 권한 상태(마이크, 손쉬운 사용)
- 다듬기 확인 결과: 쓴 모델, 걸린 시간, 오류가 있었다면 조치한 내용
- 개인 사전: 만들었는지, 항목 수, 스타일 지시를 바꿨는지
- 사용자가 아직 해야 하는 일

## 지우는 법

```sh
pkill -x Sulsul
rm -rf /Applications/Sulsul.app
rm -rf ~/Library/Application\ Support/Sulsul ~/Library/Logs/Sulsul
defaults delete dev.sulsul.Sulsul
```

마이크와 손쉬운 사용 목록의 항목은 시스템 설정에서 직접 지웁니다.
