# 여러 기기에서 같은 사전·다듬기 지시 쓰기

개인 사전과 다듬기 지시(설정의 "스타일 지시")를 Cloudflare Worker 하나에 올려 두고 Mac·iPhone·Android에서 받아 씁니다. Cloudflare R2에 `dictionary.csv`와 `style.txt`로 저장되고, **키와 시크릿이 둘 다 맞아야** 받거나 올릴 수 있습니다. 받아쓰기는 늘 그 기기의 사전과 설정을 읽으므로, 서버는 주고받을 때만 쓰입니다. 쓰는 양이 적어 Cloudflare 무료 범위 안에서 돌아갑니다.

- **Mac**: 설정 > **동기화** 탭에 휴대폰과 같은 주소를 넣고 "저장"합니다. 단추는 다섯입니다(메뉴바 아이콘 > **사전과 다듬기 지시 동기화** ▸ 에도 같은 것이 있습니다).
  - **서버와 비교**: 사전과 스타일 지시가 서버와 어떻게 다른지 줄 단위로 보여 줍니다(− 서버에만, + 이 Mac 에만). 아무것도 바꾸지 않습니다.
  - **원문 보기**: 왼쪽에 서버, 오른쪽에 이 Mac의 사전이나 스타일 지시를 그대로 보여 줍니다. 아무것도 바꾸지 않습니다.
  - **올리기**: 이 Mac 것을 올립니다. 마지막 동기화 뒤 서버도 바뀌었으면 멈추고 "서버 것을 덮어쓰고 올리기"를 보입니다.
  - **내려받기**: 서버 것을 받습니다. 마지막 동기화 뒤 이 Mac 도 바뀌었으면 멈추고 "이 Mac 것을 덮어쓰고 내려받기"를 보입니다.
  - **알아서 맞추기**: 마지막 동기화 뒤 이 Mac에서 사전이나 스타일 지시를 고쳤으면 올리고, 아니면 서버 것을 받습니다. 양쪽에서 다 고쳤거나, 이 Mac에서 처음 동기화하는데 서로 다르면 덮어쓰지 않고 멈추며, "서버 것으로 바꾸기"와 "이 Mac 것으로 덮어쓰기" 중에서 고릅니다.

  단추는 앱 안에 들어 있는 `scripts/sync-dictionary.sh`를 실행하므로(`diff`, `raw`, `push`, `pull`, `sync`, 고를 때는 `--force`), 터미널에서 스크립트로 주고받아도 같습니다. 주소는 나눠서 키체인(`sulsul-dictionary-sync`)에 저장합니다. 받은 다듬기 지시는 술술이 다음에 다듬을 때부터 씁니다(앱을 다시 띄우지 않아도 됩니다).
- **iPhone·Android**: 앱의 설정 > **사전·다듬기 동기화**에 받기 전용 주소(아래 "주소 하나로 받기")를 넣고 "동기화"를 누릅니다. 주소는 하나입니다. 앱이 같은 주소·같은 키로 사전과 다듬기 지시를 함께 받습니다. 사전은 지금 사전에 덧붙이고(지우거나 바꾸지 않음), 다듬기 지시는 받은 것으로 바꿉니다(전 지시는 "이전 값"). 휴대폰에서는 올리지 않습니다.
- 다듬기 지시를 사전 CSV 안에 섞지 않은 것은, 예전 판 앱이 그 파일을 사전으로만 읽어 다듬기 문장이 사전 항목으로 들어가기 때문입니다.

| 파일 | 하는 일 |
|---|---|
| `sync/worker/` | 사전(`/dictionary.csv`)과 다듬기 지시(`/style.txt`)를 주고받는 Worker. 계정 정보는 들어 있지 않고, wrangler에 로그인한 계정으로 배포됩니다 |
| `scripts/sync-dictionary.sh` | 이 Mac과 Worker 사이에서 사전과 다듬기 지시를 주고받습니다. 주소·키·시크릿은 키체인(`sulsul-dictionary-sync`)에서 읽습니다. 다듬기 지시는 술술 설정(`defaults`의 `styleInstructions`)에서 읽고 씁니다. 앱을 빌드할 때 앱 안에도 넣어, 설정의 동기화 탭과 메뉴바 동기화 메뉴가 이것을 실행합니다 |

## 서버 만들기 (처음 한 번)

```sh
cd sync/worker
npx wrangler@4 login                               # 이미 로그인했으면 건너뜁니다
npx wrangler@4 r2 bucket create sulsul-dictionary
npx wrangler@4 deploy                              # 출력의 https://sulsul-dictionary.<하위 도메인>.workers.dev 가 주소입니다
```

배포 직후에는 비밀값이 없어 모든 요청에 503을 돌려줍니다. 키와 시크릿을 만들어 Worker와 이 Mac의 키체인에 같이 넣고, 지금 사전을 올립니다.

```sh
export SULSUL_SYNC_URL="https://sulsul-dictionary.<하위 도메인>.workers.dev"
export SULSUL_SYNC_KEY="sulsul-$(openssl rand -hex 6)"
export SULSUL_SYNC_SECRET="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')"
printf %s "$SULSUL_SYNC_KEY" | npx wrangler@4 secret put DICT_KEY
printf %s "$SULSUL_SYNC_SECRET" | npx wrangler@4 secret put DICT_SECRET
cd ../.. && scripts/sync-dictionary.sh setup && scripts/sync-dictionary.sh push
unset SULSUL_SYNC_URL SULSUL_SYNC_KEY SULSUL_SYNC_SECRET
```

## 다른 Mac에서

술술을 설치한 뒤 설정 > 동기화 탭에 휴대폰과 같은 주소(아래 "주소 하나로 받기")를 넣고 "알아서 맞추기"를 누르면 됩니다. 이 Mac 사전이나 스타일 지시가 서버 것과 다르면 멈추고 고르게 합니다. 새로 설치한 Mac이면 "서버 것으로 바꾸기"를 누릅니다(전 사전은 `dictionary.backup.csv`). 터미널에서 하려면 이 폴더에서:

```sh
scripts/sync-dictionary.sh setup    # 주소, 키, 시크릿을 묻습니다
scripts/sync-dictionary.sh pull
```

세 값은 이미 설정한 Mac에서 꺼냅니다. 시크릿은 메신저나 메일로 보내지 말고 직접 옮겨 적거나 비밀번호 관리자를 거칩니다.

```sh
for a in url key secret; do security find-generic-password -s sulsul-dictionary-sync -a $a -w; done
```

## 주소 하나로 받기

스크립트 없이 브라우저나 curl 한 줄로 받을 수 있게, 키와 시크릿을 주소에 넣은 링크도 됩니다.

```sh
scripts/sync-dictionary.sh url | pbcopy     # 링크를 클립보드로 복사합니다(화면에 찍지 않음)
curl -o "$HOME/Library/Application Support/Sulsul/dictionary.csv" "<복사한 링크>"
```

설정 > 동기화 탭의 "주소 복사"도 같은 링크를 클립보드에 넣습니다.

- Worker 를 다른 앱과 묶어 경로 아래에 둬도 됩니다. 그때 주소는 `https://<Worker 주소>/sulsul/dictionary.csv?key=…&secret=…` 처럼 경로 앞부분이 붙고, Mac 은 그 앞부분까지를 서버 주소로 저장합니다.

- 휴대폰과 브라우저에서는 이 링크로 **받기만** 됩니다. Mac(설정의 동기화 탭이나 `push`)은 링크를 키·시크릿으로 나눠 머리글로 보내므로 올리기도 됩니다.
- 링크에 시크릿이 그대로 들어 있습니다. 브라우저 기록, 셸 기록, 메신저 미리보기에 남을 수 있으니 공개된 곳에 붙이지 않습니다. 새어 나갔으면 시크릿을 바꿉니다(아래).
- 이렇게 받으면 마지막 동기화 기록이 남지 않습니다. 그 Mac에서 나중에 고쳐 올리려면 `setup` 후 `pull`부터 합니다.

## 평소에

- 사전이나 다듬기 지시를 고친 Mac에서 `push`, 쓰는 Mac에서 `pull` 합니다. 어느 쪽인지 따지지 않으려면 `sync`(설정의 "알아서 맞추기"와 같다)를 씁니다. 둘을 함께 주고받고, 차이는 `diff`로 봅니다.
- 마지막으로 주고받은 뒤 양쪽이 다 바뀌었으면(사전과 다듬기 지시를 따로 본다) 덮어쓰지 않고 멈춥니다(끝 상태 3). `diff`로 보고 남길 쪽에서 `push --force` 또는 `pull --force` 합니다.
- `pull`은 이 Mac의 전 사전을 `dictionary.backup.csv`로, 전 다듬기 지시를 술술 설정의 "이전 값"으로 남깁니다. 서버는 `push`될 때마다 바로 전 판을 `dictionary.prev.csv`·`style.prev.txt`로 남깁니다.
- 이 Mac에서 다듬기 지시를 한 번도 바꾸지 않았으면(기본값) `push`는 다듬기 지시를 올리지 않습니다.
- 서버를 이 판으로 처음 올리면(다듬기 지시를 다루기 전 Worker를 쓰고 있었다면) `sync/worker`에서 `npx wrangler@4 deploy`를 한 번 다시 합니다. 그 전에는 휴대폰과 Mac의 `pull`이 사전만 받고, `push`는 사전을 올린 뒤 다듬기 지시에서 멈추며 그렇게 알려 줍니다.

```sh
cd sync/worker && npx wrangler@4 r2 object get sulsul-dictionary/dictionary.prev.csv --remote --file prev.csv
```

- 키나 시크릿을 바꾸려면 `secret put`을 다시 하고, Mac마다 `setup`을 다시 하거나 설정에 새 주소를 넣습니다. 서버 주소가 같으면 마지막 동기화 기록은 그대로 둡니다.
- 그만 쓰려면 `npx wrangler@4 delete`로 Worker를 지우고 Cloudflare 대시보드에서 `sulsul-dictionary` 버킷을 지웁니다. Mac에서는 `security delete-generic-password -s sulsul-dictionary-sync -a <url|key|secret>`로 키체인 항목을 지웁니다.
