# 술술 (Sulsul)

맥용 받아쓰기 메뉴바 앱의 소스다. 사용법은 `README.md`, 코드 구조와 시험 방법은 `DEVELOPMENT.md`에 있다.

- 설치해 달라는 요청을 받으면 `INSTALL.md`를 처음부터 순서대로 따른다.
- 사전에 낱말을 넣어 달라는 요청을 받으면 `~/Library/Application Support/Sulsul/dictionary.csv`에 한 줄을 더한다(`표기,잘못 받아 적히는 말|또 다른 말`). 넣는 기준은 `README.md`의 "개인 사전"에 있다. 받아쓸 때마다 다시 읽는 파일이라 앱을 다시 빌드하거나 띄울 필요가 없다. 이미 있는 항목을 빼거나 바꿀 때는 사용자에게 먼저 묻는다. 사전을 동기화하는 Mac(`security find-generic-password -s sulsul-dictionary-sync -a url`이 값을 내면)에서는 고치기 전에 `scripts/sync-dictionary.sh pull`, 고친 뒤 `push`를 한다(`sync/README.md`). 이 스크립트는 다듬기 지시(설정의 스타일 지시)도 함께 주고받는다. 설정 창의 동기화 탭과 메뉴바 "사전과 다듬기 지시 동기화"도 앱 안에 넣은 같은 스크립트(`diff`, `push`, `pull`, `sync`)를 실행하므로 동기화 기록을 함께 쓴다. 동기화 주소에는 시크릿이 들어 있으니 출력하거나 기록에 남기지 않는다.
- 다듬는 방법은 구독(`claude -p`)이 기본이고 설정에서 Claude API 키로 바꿀 수 있다(`PolishBackend.swift`). 키는 키체인 `sulsul-claude-api-key`에 있다. 출력하거나 기록, 명령줄 인자에 남기지 않고, 대화로 받지도 않는다(사용자가 설정 창에서 직접 넣는다).
- 설정 창은 `Activation.present`(`Sources/Sulsul/Activation.swift`)로 연다. 열려 있는 동안 Dock 과 ⌘Tab 에 나타나고, 다른 앱이 앞에 있어도 맨 앞에 온다(`NSApp.activate()` 만으로는 macOS 14 부터 거절될 수 있다). 로그에 "설정 창 열림: 앞에 있음/없음"이 남는다.
- 빌드는 `swift build`, 테스트는 `swift test`, 설치는 `scripts/build-app.sh --install`, 배포용 묶음은 `scripts/make-package.sh`다.
- 앱 식별자는 `dev.sulsul.Sulsul`이다. 시스템이 마이크·손쉬운 사용 권한을 이 식별자로 기억하므로, 바꾸면 쓰던 사람이 권한을 다시 허용해야 한다. 0.1.0은 이름이 "말글(Malgeul)", 식별자가 `dev.mal.Mal`이었고, 그때의 설정과 자료 폴더는 처음 띄울 때 옮겨 온다. 옛 이름은 이 옮기기 코드와 `INSTALL.md`의 "0.1.0에서 올리는 경우"에만 남긴다.
- 마이크와 화면 없이 확인할 때는 `Sulsul --selftest ...`를 쓴다(`Sources/Sulsul/SelfTest.swift`).
- 키 입력을 합성하는 전체 경로 시험(`scripts/e2e`)은 사용자가 키보드를 쓰지 않을 때만 돌린다.
