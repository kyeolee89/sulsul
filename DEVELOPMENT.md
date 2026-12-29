# 술술 개발 안내

술술의 코드를 고치거나 배포 묶음을 만들 때 보는 문서입니다. 쓰는 법은 [README.md](README.md), 설치는 [INSTALL.md](INSTALL.md)에 있습니다.

## 흐름

```
단축키 ─┬─ 마이크 녹음 ──▶ SpeechAnalyzer ──▶ 받아쓴 글
        └─ claude 프로세스(또는 API 연결) 준비 ───┐
단축키 ──▶ 받아쓰기 확정 ──▶ 사전 치환 ──▶ Claude 다듬기 ◀┘
                                           │
                              결과 검사 ──▶ 사전 치환 ──▶ 붙여넣기(⌘V)
```

- **받아쓰기**: 기본 설정의 인식기는 말이 끝나거나 쉴 때에야 결과를 몰아서 내놓습니다. 그래서 화면 표시용으로 "빠른 결과" 인식기를 별도 분석기에서 함께 돌리고, 넣을 글은 기본 인식기의 결과를 씁니다. 빠른 쪽은 정확도가 낮아 최종 글로 쓰지 않습니다.
- **다듬기**: 녹음을 시작할 때 `claude -p` 프로세스를 미리 띄워 두어, 말이 끝난 뒤에는 모델 호출 시간만 남게 합니다. 4초 안에 답이 없으면 빠른 모델(Haiku)에도 같은 글을 보내 먼저 오는 쪽을 쓰고, 8초를 넘기면 받아쓴 글을 그대로 넣습니다. 이 시간들은 `Polisher.swift`의 `PolishTiming`에 있습니다. 생각 수준(effort)은 `low`로 고정합니다. 2026-12에 합성한 글 15종(38~662자)으로 견줘 보니 medium과 high는 긴 글에서 1.3~3배 느려 제한 시간을 넘기기 쉬웠고, `low`가 내용을 빠뜨린 한 가지는 프롬프트 규칙으로 고쳐졌습니다. 잘못 받아 적힌 낱말을 고치는 규칙도 실제 글 60건으로 다섯 가지를 견줘 봤지만 지금 것보다 나은 것이 없었습니다. "짐작이면 그대로 두라"를 강조하면 엉뚱하게 바꾸는 일은 줄지만 고쳐야 할 말까지 남깁니다. 반복해서 틀리는 이름은 규칙이 아니라 사전으로 고칩니다.
- **다듬는 방법**: 구독(`claude -p`)이 기본이고, 설정에서 Claude API 키로 바꿀 수 있습니다. 어느 쪽이든 `PolishSession`을 만드는 곳만 다르고(`PolishBackend`) 프롬프트, 기다리는 시간, 결과 검사는 같습니다. API 쪽은 녹음을 시작할 때 요금이 나가지 않는 모델 조회로 연결을 열어 둡니다. 한쪽이 실패해도 다른 쪽으로 넘어가지 않습니다.
- **프롬프트로 다듬기**: 메뉴바 "최근 결과"의 "프롬프트로 다듬어 복사"가 씁니다. 기본 다듬기를 마친 글의 배열만 바꾸고 내용은 채우지 않으며, 지시서가 아니라 사용자가 생각을 정리해 다시 말한 글처럼 쓰는 것이 원칙입니다. "~하면 좋을 것 같아"를 "~해 줘"로 바꾸거나 항목을 "~하기"로 끝내면 정한 것과 생각해 본 것이 똑같아 보입니다. 규칙을 고칠 때는 `--selftest refine`으로 실제로 받아쓴 글 여러 개를 돌려, 말하지 않은 요구사항이 생기거나 조건의 범위와 세기가 달라지지 않는지 봅니다. 같은 규칙도 돌릴 때마다 결과가 달라지므로, 고치기 전 규칙을 두 번 돌린 차이보다 큰지 견줍니다. 2026-12에 처음 보는 글 48개로 가린 채 견줬을 때 정리한 글과 기본 다듬기는 요청을 받은 모델이 이해한 정도가 같았습니다. 그래서 자동으로 적용하지 않고 고를 때만 씁니다. 급한 일이 아니므로 빠른 모델로 넘어가지 않고 30초까지 기다리며(`PolishTiming.refineDeadline`), 실패하면 클립보드를 건드리지 않습니다.
- **Claude 계정**: 기본 로그인과 Orca가 계정마다 만들어 두는 설정 폴더(`~/Library/Application Support/orca/claude-profiles/<계정>/home`)를 찾아 목록으로 보여 줍니다. 계정 이름은 Claude Code가 각 설정 폴더에 적어 둔 `.claude.json`에서 읽습니다. 고른 계정이 사용 한도에 걸렸거나 만료되면(자동 전환을 켠 경우) 다음 계정의 프로세스를 그때 띄워 다듬고, 걸린 계정은 풀리는 시각까지 건너뜁니다. 넘어가는 그 한 번만 1초쯤 더 걸립니다.
- **사전**: 받아쓸 때마다 사전 파일을 다시 읽습니다. 그래서 파일을 고치면 다음 받아쓰기부터 반영됩니다.
- **마이크**: 엔진을 만드는 데 0.09초, 켜는 데 0.05초가 듭니다(내장 마이크). 토글 방식에서는 단축키를 누르는 순간 엔진을 만들어 두고 떼는 순간 켭니다. 만들어 두는 것만으로는 마이크 표시등이 켜지지 않습니다. 마이크는 소리를 0.1초씩 묶어 넘겨주므로, 끌 때는 키를 뗀 순간까지의 소리가 넘어올 때까지만 기다립니다. 받아쓰는 도중에 입력 장치가 바뀌면 새 장치로 다시 켭니다.
- **키 감시**: 이벤트 탭을 둘 씁니다. 단축키를 가리는 탭은 듣기 전용이라, 술술이 느려지거나 멈춰도 시스템의 키 입력이 밀리지 않습니다. Esc를 가로채는 탭은 받아쓰기나 다듬기가 진행 중일 때만 켭니다. 다른 프로세스가 만들어 보낸 키 입력(술술이 보내는 ⌘V 포함)은 사용자가 누른 것으로 치지 않습니다.
- **claude 실행 옵션**: `--safe-mode`로 개인 CLAUDE.md·훅·플러그인을 읽지 않게 하고, `--no-session-persistence`로 받아쓴 내용을 대화 기록에 남기지 않습니다.

## 코드 구성

| 위치 | 내용 |
|---|---|
| `Sources/SulsulCore` | 화면과 무관한 로직. 단위 테스트 대상 |
| `UserDictionary.swift` | 사전 모델, 치환, 용어집 |
| `DictionaryStore.swift` | 사전 파일(CSV) 형식과 읽기·쓰기 |
| `PromptBuilder.swift` | 다듬기 규칙(프롬프트). 기본 다듬기(`PolishMode.speech`)와 프롬프트로 정리(`.prompt`). 설정의 "적용되는 프롬프트 보기"(`PromptSheet.swift`)가 이것을 그대로 보여 줍니다 |
| `PolishPipeline.swift` | 사전 치환 → 다듬기 → 결과 검사 → 사전 치환. 앱과 `--selftest`가 함께 씁니다 |
| `PolishSanitizer.swift` | 다듬은 결과를 받아들일지 검사 |
| `Polisher.swift` | 다듬기 모델, 결과, 오류, 다듬기 한 번을 나타내는 `PolishSession` |
| `PolishBackend.swift` | 다듬는 방법(구독, API 키) 고르기와 API 키로 쓸 모델 이름. 새 모델이 나오면 여기서 올립니다 |
| `ClaudeAPI.swift` | Claude API 호출. iPhone 앱(sulsul-ios)의 같은 파일에서 가져왔습니다 |
| `ModelChoice.swift` | API 키로 쓸 모델 고르기: 계열마다 최신 찾기, 새 버전 권하기, 목록에서 빠진 모델 바꾸기. iPhone 앱의 것과 같은 파일이고 Android 판(`ModelChoice.kt`)도 규칙이 같습니다 |
| `ClaudeCodeSession.swift`, `HedgedSession.swift` | `claude -p` 호출과, 느릴 때 빠른 모델을 함께 쓰고 제한 시간을 지키는 장치 |
| `ClaudeAccounts.swift` | Claude 로그인 찾기, 써 볼 순서, 한도에 걸린 로그인 건너뛰기와 다음 로그인으로 넘어가기 |
| `Transcription.swift` | SpeechAnalyzer 준비와 받아쓰기 세션 |
| `Hotkey.swift` | 단축키 종류와 눌림 판정 |
| `HistoryStore.swift` | 최근 결과 보관 |
| `Sources/Sulsul` | 메뉴바 앱 |
| `DictationController.swift` | 전체 흐름 조율. 자동 종료 시간(5분)도 여기 있습니다 |
| `HotkeyMonitor.swift` | 전역 키 이벤트 감시 |
| `AudioCapture.swift` | 마이크 입력. 엔진 미리 준비, 끝부분 받기, 입력 장치 변경 대응 |
| `TextInserter.swift` | 클립보드와 ⌘V로 붙여넣기, 클립보드 복원 |
| `HUD.swift` | 화면 아래 상태 창 |
| `SettingsView.swift`, `AppSettings.swift` | 설정 창과 설정 값 |
| `APIKeyStore.swift` | Claude API 키를 키체인(`sulsul-claude-api-key`)에 넣고 읽기. 임시 서명이라 앱이 직접 읽으면 허용 창이 뜨므로 `/usr/bin/security`를 거칩니다 |
| `SyncScript.swift` | 설정의 동기화 탭과 메뉴바 "사전과 다듬기 지시 동기화". 앱 묶음에 넣은 `scripts/sync-dictionary.sh`(sync, push, pull, diff, raw)를 실행합니다. 원문 보기 화면은 `RawTextSheet.swift`. 주소 나누기는 `SulsulCore/SyncLink.swift`, diff 출력 나누기는 `SulsulCore/SyncDiff.swift` |
| `LoginItem.swift` | "로그인할 때 술술 실행" |
| `SelfTest.swift` | 마이크와 화면 없이 확인하는 명령줄 모드 |

## 빌드와 시험

```sh
swift test                         # 단위 테스트
scripts/build-app.sh               # build/Sulsul.app 생성
scripts/build-app.sh --install     # 빌드해 /Applications 에 설치하고 실행
```

마이크와 화면 없이 경로별로 확인할 수 있습니다. 앱과 같은 코드를 지나고, 모델·Claude 설정 폴더·스타일 지시·인식 언어·사전은 앱에 저장된 것을 씁니다.

```sh
BIN=/Applications/Sulsul.app/Contents/MacOS/Sulsul
$BIN --selftest transcribe 음성.aiff              # 받아쓰기만
$BIN --selftest polish "어 내일 음 네 시에 보자"     # 사전 치환과 다듬기
$BIN --selftest refine "받아쓴 긴 글"               # 최근 결과의 "프롬프트로 다듬어 복사"와 같은 다듬기(복사하지 않음)
$BIN --selftest pipeline 음성.aiff                # 받아쓰기부터 다듬기까지
$BIN --selftest replace 글.txt                   # 사전 치환으로 바뀌는 곳만 집계
$BIN --selftest mic                              # 마이크를 켰다 꺼 보고 걸리는 시간만 잼(소리는 버림)
$BIN --selftest login-item status                # "로그인할 때 술술 실행"을 보거나 바꿈: status, on, off
$BIN --selftest models                           # API 키로 쓸 수 있는 모델 목록과, 고른 모델보다 새 버전이 있는지
$BIN --selftest logins                           # 이 Mac에서 찾은 Claude 로그인과, 다듬을 때 써 볼 순서
$BIN --selftest sync status                      # 사전과 다듬기 지시 동기화: status(설정 여부), run(동기화 탭의 "알아서 맞추기"), diff("서버와 비교" 요약), setup(주소를 표준 입력으로)
```

| 옵션 | 뜻 |
|---|---|
| `--model opus\|sonnet\|haiku`(API 키로 다듬을 때는 `claude-opus-5-6` 같은 모델 ID도), `--config-dir <경로>`, `--style <지시>`, `--locale <언어>` | 저장된 설정 대신 이 값으로 확인. `--config-dir`에 `;`로 나눠 여러 개를 주면 그 순서대로 넘어갑니다(결과의 `polish_account`가 몇 번째를 썼는지) |
| `--provider subscription\|api` | 저장된 다듬는 방법 대신 이것으로 확인. API 키는 앱에 저장된 것을 쓰고, 다른 키로 확인하려면 환경 변수 `SULSUL_API_KEY`로 줍니다 |
| `--dictionary <CSV 파일>` | 앱의 사전 대신 이 파일로 확인. 사전 초안을 시험할 때 씁니다 |
| `--app <앱 이름>` | 그 앱에서 입력하는 것으로 치고 다듬기. 앱별 스타일 지시를 확인할 때 씁니다 |
| `--no-hedge` | 주 모델만 쓰고 답을 끝까지 기다림. 그 모델을 쓸 수 있는 계정인지 볼 때 씁니다 |
| `--realtime` | 음성 파일을 실제 속도로 넣음. 글자가 언제부터 보이는지(`partial_timeline`) 볼 때 씁니다 |
| `--rounds <횟수>`, `--hold <초>` | `mic`에서 되풀이할 횟수와, 단축키를 누르고 있는 시간(엔진 준비와 켜기 사이) |
| `--out <파일>` | 결과 JSON을 파일에도 씀 |

`mic`의 결과에서 `first_sound_ms`는 켜 달라고 한 뒤 첫 소리가 잡히기까지(이만큼의 앞부분은 녹음되지 않음), `stop_ms`는 끝부분을 마저 받고 끄는 데 걸린 시간입니다. 터미널에서 실행하면 마이크 권한은 그 터미널의 것을 씁니다.

화면을 확인할 때는 앱을 이렇게 띄웁니다(떠 있는 술술을 먼저 끕니다).

```sh
open /Applications/Sulsul.app --args --show-settings dictionary   # 설정 창을 바로 엶: general, dictionary, permissions
open -g /Applications/Sulsul.app --args --show-settings general --behind   # 앞으로 가져오지 않고 다른 창 뒤에 엶(캡처용)
open /Applications/Sulsul.app --args --demo-hud                   # 상태 창의 세 가지 모습과, 긴 글에서 위로 늘어나는 모습을 차례로 보여 줌
open --env SULSUL_DEBUG_KEYS=1 /Applications/Sulsul.app          # 어떤 키 이벤트가 오는지 로그에 남김(키 값은 남기지 않음)
```

로그는 `~/Library/Logs/Sulsul/sulsul.log`에 남습니다.

### 전체 경로 시험

단축키부터 글 입력까지를 스피커와 마이크 없이 확인합니다. 합성 키로 단축키를 누르고, 합성한 음성 파일을 마이크 자리에 넣고, 시험용 입력 창에 들어간 글을 읽습니다. 단축키가 오른쪽 Option·토글 방식일 때를 기준으로 합니다.

```sh
scripts/e2e/prepare.sh                      # build/e2e 에 도구와 시험 음성 준비
pkill -x Sulsul
open --env "SULSUL_TEST_AUDIO=$PWD/build/e2e/current.aiff" /Applications/Sulsul.app
python3 build/e2e/driver.py main            # 여러 경우를 차례로 실행하고 결과 출력
pkill -x Sulsul; open /Applications/Sulsul.app    # 평소 상태로 되돌리기
```

시험 중에는 시험용 창이 맨 앞에 뜨고 키 입력이 자동으로 들어가므로, 키보드를 쓰지 않을 때 돌립니다. 다른 도구가 단축키로 쓰는 키는 합성해 보내지 않도록 주의합니다.

- 끝나면 시험용 창을 닫고, "최근 결과"를 시험 전 내용으로 되돌려 놓습니다. 되돌린 내용은 술술을 다시 띄울 때 반영됩니다.
- 다듬기는 앱에 저장된 Claude 로그인을 씁니다. 저장된 설정을 바꾸지 않고 이번 실행에만 다른 값을 쓰려면 `open` 명령 끝에 `--args -claudeConfigDirectory <폴더>`처럼 설정 이름과 값을 붙입니다.
- 합성한 일반 키는 술술이 사용자가 누른 것으로 치지 않으므로, "Option+글자" 같은 조합 키 판정은 단위 테스트(`HotkeyTests`)로 확인합니다.

## 배포

```sh
scripts/make-package.sh            # dist/sulsul-<버전>.zip: 소스, INSTALL.md, 빌드된 앱
scripts/make-dmg.sh                # dist/Sulsul-<버전>.dmg: 앱만
```

묶음과 DMG에는 개인 사전과 설정이 들어가지 않습니다.

## 코드 서명과 권한

서명 인증서 없이 임시 서명으로 빌드합니다. 임시 서명은 빌드할 때마다 해시가 바뀌어 권한을 다시 허용해야 하므로, 빌드 스크립트가 서명 조건을 앱 식별자(`dev.sulsul.Sulsul`) 기준으로 지정합니다. 같은 식별자로 서명한 다른 앱도 이 권한을 쓸 수 있다는 뜻이므로, 더 엄격하게 하려면 서명 인증서를 만들어 `SIGN_IDENTITY=<인증서 이름> scripts/build-app.sh`로 빌드합니다.

시스템은 권한을 앱 식별자별로 기억합니다. 식별자를 바꾸면 쓰던 사람이 권한을 다시 허용해야 하므로 바꾸지 않습니다. (0.1.0은 이름이 "말글(Malgeul)", 식별자가 `dev.mal.Mal`이었습니다. 그때의 설정과 자료 폴더는 새 판을 처음 띄울 때 옮겨 옵니다. `AppPaths.migrateLegacyData`와 `AppSettings` 참고.)

## 아이콘

`Resources/AppIcon.icns`는 Microsoft Fluent Emoji의 "Studio microphone"(MIT 라이선스)을 둥근 사각형 바탕에 올려 만든 것입니다. 원본과 라이선스 전문은 `Resources/icon-source/`에 있고, `scripts/make-icon.sh`로 다시 만듭니다.
