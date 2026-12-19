#!/bin/bash
# 술술 개인 사전과 다듬기 지시(스타일 지시)를 여러 기기에서 같이 쓰도록 Cloudflare Worker(sync/worker)와 주고받는다.
#
#   scripts/sync-dictionary.sh setup           Worker 주소·키·시크릿을 키체인에 저장한다 (Mac마다 처음 한 번)
#   scripts/sync-dictionary.sh pull [--force]  서버 것을 받아 이 Mac 사전·다듬기 지시를 바꾼다 (전 사전은 dictionary.backup.csv)
#   scripts/sync-dictionary.sh push [--force]  이 Mac 사전·다듬기 지시를 서버에 올린다 (서버는 바로 전 판을 남긴다)
#   scripts/sync-dictionary.sh sync            마지막으로 주고받은 뒤 이 Mac에서 바뀐 것은 올리고, 아니면 받는다 (앱의 "동기화" 단추)
#   scripts/sync-dictionary.sh diff            서버와 이 Mac의 차이를 본다
#   scripts/sync-dictionary.sh raw <폴더>      서버와 이 Mac의 원문을 폴더에 담는다 (앱의 "원문 보기")
#   scripts/sync-dictionary.sh url             키·시크릿이 든 받기 전용 주소를 출력한다 (| pbcopy 로 복사)
#
# 사전과 다듬기 지시마다 마지막으로 주고받은 판을 기억해 두고, 그 뒤 반대쪽이 바뀌었으면 덮어쓰지 않고 멈춘다(끝 상태 3).
# 그럴 때는 diff 로 보고 남길 쪽을 정한 뒤 --force 를 붙인다.
# 다듬기 지시는 술술 앱 설정(defaults의 styleInstructions)에 있다. 앱은 다듬을 때마다 다시 읽는다.
set -euo pipefail

SERVICE="${SULSUL_SYNC_SERVICE:-sulsul-dictionary-sync}"   # 키체인 항목 이름. 시험할 때만 바꾼다
DIR="${SULSUL_SUPPORT_DIR:-$HOME/Library/Application Support/Sulsul}"
DOMAIN="${SULSUL_DEFAULTS_DOMAIN:-dev.sulsul.Sulsul}"       # 술술 앱 설정. 시험할 때만 바꾼다
DICT="$DIR/dictionary.csv"
STATE="$DIR/dictionary.sync"   # 1줄: 마지막으로 주고받은 서버 판, 2줄: 그때 이 Mac 사전의 해시
STYLE_STATE="$DIR/style.sync"  # 다듬기 지시. 같은 형식
TMP="$(mktemp -d -t sulsul-sync)"
trap 'rm -rf "$TMP"' EXIT

die() { printf '✖ %s\n' "$*" >&2; exit 1; }
# conflict <무엇이 바뀌었는지> <명령줄에서 할 일> — 양쪽이 다 바뀌어 멈춘다. sync 는 나머지 것을 마저 하고 끝에 3으로 끝낸다.
# 앱(SULSUL_SYNC_FROM_APP)은 할 일을 단추로 보여 주므로 명령 안내를 붙이지 않는다.
conflict() {
  printf '✖ %s\n' "$1" >&2
  if [ -z "${SULSUL_SYNC_FROM_APP:-}" ]; then printf '  %s\n' "$2" >&2; fi
  if [ -n "${SYNCING:-}" ]; then CONFLICT=1; return 0; fi
  exit 3
}
keychain() { security find-generic-password -s "$SERVICE" -a "$1" -w 2>/dev/null; }
hash_of() { if [ -f "$1" ]; then shasum -a 256 "$1" | cut -d' ' -f1; else echo none; fi; }
entries() { echo $(( $(grep -c . "$1") - 1 )); }
lines() { grep -c . "$1" || true; }
saved() { if [ -f "$2" ]; then sed -n "${1}p" "$2"; fi; }
remember() { printf '%s\n%s\n' "$1" "$(hash_of "$DICT")" > "$STATE"; }

# 이 Mac의 다듬기 지시를 $TMP/style.local 로 꺼낸다. 앱에서 한 번도 바꾸지 않았으면(기본값) 파일을 만들지 않는다.
local_style() {
  rm -f "$TMP/style.local"
  local text
  if text="$(defaults read "$DOMAIN" styleInstructions 2>/dev/null)" && [ -n "$text" ]; then
    printf '%s' "$text" > "$TMP/style.local"
  fi
}
remember_style() { local_style; printf '%s\n%s\n' "$1" "$(hash_of "$TMP/style.local")" > "$STYLE_STATE"; }

setup() {
  local url="${SULSUL_SYNC_URL:-}" key="${SULSUL_SYNC_KEY:-}" secret="${SULSUL_SYNC_SECRET:-}"
  [ -n "$url" ] || read -r -p "Worker 주소 (https://sulsul-dictionary.<하위 도메인>.workers.dev): " url
  [ -n "$key" ] || read -r -p "키: " key
  [ -n "$secret" ] || { read -r -s -p "시크릿 (입력한 글자는 보이지 않습니다): " secret; echo; }
  [ -n "$url" ] && [ -n "$key" ] && [ -n "$secret" ] || die "주소, 키, 시크릿을 모두 넣어야 합니다"
  case "$url" in https://*|http://localhost:*|http://127.0.0.1:*) ;; *) die "주소는 https:// 로 시작해야 합니다" ;; esac
  url="${url%/}"
  # 서버가 바뀌면 마지막 동기화 기록은 쓸모가 없다. 키나 시크릿만 바꾼 것이면 남긴다.
  if [ "$(keychain url || true)" != "$url" ]; then rm -f "$STATE" "$STYLE_STATE"; fi
  security add-generic-password -U -s "$SERVICE" -a url -w "$url"
  security add-generic-password -U -s "$SERVICE" -a key -w "$key"
  security add-generic-password -U -s "$SERVICE" -a secret -w "$secret"
  echo "키체인($SERVICE)에 저장했습니다. 이어서 pull 로 서버 것을 받거나, 처음이면 push 로 올립니다."
}

load() {
  URL="$(keychain url)" && KEY="$(keychain key)" && SECRET="$(keychain secret)" \
    || die "동기화 설정이 없습니다. 먼저 $0 setup"
}

# call <GET|PUT> <경로> [curl 옵션...] — 본문은 $TMP/body, 머리글은 $TMP/head 에 두고 HTTP 상태를 출력한다.
# 키·시크릿은 명령줄 인자로 넘기지 않는다(다른 프로세스가 ps 로 볼 수 있다).
call() {
  local method="$1" path="$2"; shift 2
  curl -sS --max-time 20 -X "$method" -o "$TMP/body" -D "$TMP/head" -w '%{http_code}' \
    -H @<(printf 'X-Sulsul-Key: %s\nX-Sulsul-Secret: %s\n' "$KEY" "$SECRET") \
    "$@" "$URL/$path" || die "서버에 연결하지 못했습니다: $URL"
}
version() { grep -i '^x-sulsul-version:' "$TMP/head" | tail -1 | cut -d: -f2 | tr -d ' \r'; }
http_fail() {
  [ "$2" = 401 ] && die "키나 시크릿이 맞지 않습니다. $0 setup 으로 다시 넣습니다"
  die "$1 (HTTP $2: $(head -c 200 "$TMP/body"))"
}

# 서버 사전을 $TMP/body 로 받는다. 서버에 사전이 없으면 1.
fetch() {
  local code; code="$(call GET dictionary.csv)"
  case "$code" in
    200) head -1 "$TMP/body" | grep -q '표기' || die "받은 내용이 술술 사전 형식이 아닙니다"; return 0 ;;
    404) return 1 ;;
    *) http_fail "사전을 받지 못했습니다" "$code" ;;
  esac
}

# 서버 다듬기 지시를 $TMP/style.remote 로 받는다. 서버에 없으면 1.
fetch_style() {
  local code; code="$(call GET style.txt)"
  case "$code" in
    200) mv "$TMP/body" "$TMP/style.remote"; return 0 ;;
    404) return 1 ;;
    *) http_fail "다듬기 지시를 받지 못했습니다" "$code" ;;
  esac
}

pull_dictionary() {
  fetch || { echo "사전: 서버에 아직 없습니다. 사전이 있는 Mac에서 먼저 push 합니다"; return; }
  apply_dictionary "${1:-}"
}

# fetch 로 받아 둔 서버 사전을 이 Mac 사전으로 삼는다.
apply_dictionary() {
  local remote; remote="$(version)"
  if [ "$(hash_of "$TMP/body")" = "$(hash_of "$DICT")" ]; then
    remember "$remote"; echo "사전: 이미 같습니다 ($(entries "$DICT")개 항목)"; return
  fi
  local base; base="$(saved 2 "$STATE")"
  if [ "${1:-}" != --force ] && [ -n "$base" ] && [ "$base" != "$(hash_of "$DICT")" ]; then
    conflict "사전: 이 Mac 사전이 마지막 동기화 뒤에 바뀌었습니다" "올리려면 push, 버리고 서버 것을 받으려면 pull --force (차이는 diff)"; return
  fi
  mkdir -p "$DIR"
  if [ -f "$DICT" ]; then cp "$DICT" "$DIR/dictionary.backup.csv"; fi
  cat "$TMP/body" > "$DICT"
  remember "$remote"
  echo "사전: 받았습니다 $(entries "$DICT")개 항목 (전 사전은 dictionary.backup.csv)"
}

pull_style() {
  fetch_style || { echo "다듬기 지시: 서버에 아직 없습니다. 이 Mac에서 push 하면 올라갑니다"; return; }
  apply_style "${1:-}"
}

# fetch_style 로 받아 둔 서버 다듬기 지시를 이 Mac 다듬기 지시로 삼는다.
apply_style() {
  local remote; remote="$(version)"
  local_style
  if [ "$(hash_of "$TMP/style.remote")" = "$(hash_of "$TMP/style.local")" ]; then
    remember_style "$remote"; echo "다듬기 지시: 이미 같습니다 ($(lines "$TMP/style.remote")줄)"; return
  fi
  local base; base="$(saved 2 "$STYLE_STATE")"
  if [ "${1:-}" != --force ] && [ -n "$base" ] && [ "$base" != "$(hash_of "$TMP/style.local")" ]; then
    conflict "다듬기 지시: 이 Mac 다듬기 지시가 마지막 동기화 뒤에 바뀌었습니다" "올리려면 push, 버리고 서버 것을 받으려면 pull --force (차이는 diff)"; return
  fi
  # 앱의 "이전 값" 단추로 되돌릴 수 있게 지금 것을 남긴다.
  if [ -f "$TMP/style.local" ]; then defaults write "$DOMAIN" styleInstructionsPrevious -string "$(cat "$TMP/style.local")"; fi
  defaults write "$DOMAIN" styleInstructions -string "$(cat "$TMP/style.remote")"
  remember_style "$remote"
  echo "다듬기 지시: 받았습니다 $(lines "$TMP/style.remote")줄 (전 지시는 앱의 \"이전 값\")"
}

push_dictionary() {
  [ -f "$DICT" ] || die "이 Mac에 사전이 없습니다: $DICT"
  head -1 "$DICT" | grep -q '표기' || die "사전 첫 줄이 머리글(표기,잘못 받아 적히는 말)이 아닙니다"
  if [ "${1:-}" != --force ] && [ -n "$(saved 1 "$STATE")" ] && [ "$(saved 2 "$STATE")" = "$(hash_of "$DICT")" ]; then
    echo "사전: 마지막 동기화 뒤로 바뀐 것이 없습니다 ($(entries "$DICT")개 항목)"; return
  fi
  local args=(-H 'Content-Type: text/csv; charset=utf-8' --data-binary @"$DICT")
  if [ "${1:-}" != --force ]; then args+=(-H "X-Sulsul-Base-Version: $(saved 1 "$STATE" | grep . || echo none)"); fi
  local code; code="$(call PUT dictionary.csv "${args[@]}")"
  case "$code" in
    200) remember "$(version)"; echo "사전: 올렸습니다 $(entries "$DICT")개 항목" ;;
    409) conflict "사전: 이 Mac과 서버 양쪽에서 마지막 동기화 뒤에 바뀌었습니다(다른 Mac에서 올림)" "차이는 diff. 서버 것을 받으려면 pull --force, 이 Mac 것으로 덮어쓰려면 push --force"; return ;;
    *) http_fail "사전을 올리지 못했습니다" "$code" ;;
  esac
}

push_style() {
  local_style
  [ -f "$TMP/style.local" ] || { echo "다듬기 지시: 이 Mac은 기본값을 써서 올리지 않습니다 (앱 설정의 스타일 지시를 저장하면 올라갑니다)"; return; }
  if [ "${1:-}" != --force ] && [ -n "$(saved 1 "$STYLE_STATE")" ] && [ "$(saved 2 "$STYLE_STATE")" = "$(hash_of "$TMP/style.local")" ]; then
    echo "다듬기 지시: 마지막 동기화 뒤로 바뀐 것이 없습니다"; return
  fi
  local args=(-H 'Content-Type: text/plain; charset=utf-8' --data-binary @"$TMP/style.local")
  if [ "${1:-}" != --force ]; then args+=(-H "X-Sulsul-Base-Version: $(saved 1 "$STYLE_STATE" | grep . || echo none)"); fi
  local code; code="$(call PUT style.txt "${args[@]}")"
  case "$code" in
    200) remember_style "$(version)"; echo "다듬기 지시: 올렸습니다 $(lines "$TMP/style.local")줄" ;;
    409) conflict "다듬기 지시: 이 Mac과 서버 양쪽에서 마지막 동기화 뒤에 바뀌었습니다(다른 Mac에서 올림)" "차이는 diff. 서버 것을 받으려면 pull --force, 이 Mac 것으로 덮어쓰려면 push --force"; return ;;
    404) die "서버가 다듬기 지시를 받지 못하는 예전 판입니다. sync/worker 에서 npx wrangler@4 deploy 로 새로 올립니다" ;;
    *) http_fail "다듬기 지시를 올리지 못했습니다" "$code" ;;
  esac
}

# 마지막으로 주고받은 뒤 이 Mac 쪽이 바뀌었으면 올리고(그 사이 서버도 바뀌었으면 409로 멈춘다), 아니면 받는다.
# 서버에 아직 없으면 올린다. 이 Mac에서 처음 동기화하는데(기록이 없다) 양쪽 내용이 다르면 멈춘다.
# 그래서 이 Mac에서 고친 것을 받아서 덮어쓰는 일은 없다.
sync_dictionary() {
  if [ -n "$(saved 1 "$STATE")" ] && [ "$(saved 2 "$STATE")" != "$(hash_of "$DICT")" ]; then
    push_dictionary
  elif fetch; then
    if [ -z "$(saved 1 "$STATE")" ] && [ -f "$DICT" ] && [ "$(hash_of "$TMP/body")" != "$(hash_of "$DICT")" ]; then
      conflict "사전: 이 Mac에서 처음 동기화하는데 이 Mac 사전과 서버 사전이 다릅니다" "차이는 diff. 서버 것을 받으려면 pull, 이 Mac 것으로 덮어쓰려면 push --force"; return
    fi
    apply_dictionary
  elif [ -f "$DICT" ]; then
    push_dictionary
  else
    echo "사전: 이 Mac과 서버 모두 아직 없습니다"
  fi
}

sync_style() {
  local_style
  if [ -n "$(saved 1 "$STYLE_STATE")" ] && [ "$(saved 2 "$STYLE_STATE")" != "$(hash_of "$TMP/style.local")" ]; then
    push_style
  elif fetch_style; then
    if [ -z "$(saved 1 "$STYLE_STATE")" ] && [ -f "$TMP/style.local" ] && [ "$(hash_of "$TMP/style.remote")" != "$(hash_of "$TMP/style.local")" ]; then
      conflict "다듬기 지시: 이 Mac에서 처음 동기화하는데 이 Mac 다듬기 지시와 서버 것이 다릅니다" "차이는 diff. 서버 것을 받으려면 pull, 이 Mac 것으로 덮어쓰려면 push --force"; return
    fi
    apply_style
  else
    push_style
  fi
}

show_diff() {
  load
  echo "== 사전"
  if fetch; then
    if diff -u --label 서버 --label "이 Mac" "$TMP/body" "$DICT"; then echo "같습니다"; fi
  else
    echo "서버에 아직 없습니다"
  fi
  echo "== 다듬기 지시"
  local_style
  if ! fetch_style; then
    echo "서버에 아직 없습니다"
  elif [ ! -f "$TMP/style.local" ]; then
    echo "이 Mac은 기본값을 씁니다. 서버 것:"; cat "$TMP/style.remote"; echo
  elif diff -u --label 서버 --label "이 Mac" "$TMP/style.remote" "$TMP/style.local"; then
    echo "같습니다"
  fi
}

# 원문을 dictionary.server, dictionary.local, style.server, style.local 로 담는다. 없는 것은 파일을 만들지 않는다.
save_raw() {
  [ -d "${1:-}" ] || die "원문을 담을 폴더를 주세요: $0 raw <폴더>"
  load
  if fetch; then cp "$TMP/body" "$1/dictionary.server"; fi
  if [ -f "$DICT" ]; then cp "$DICT" "$1/dictionary.local"; fi
  if fetch_style; then cp "$TMP/style.remote" "$1/style.server"; fi
  local_style
  if [ -f "$TMP/style.local" ]; then cp "$TMP/style.local" "$1/style.local"; fi
}

case "${1:-}" in
  setup) setup ;;
  pull) load; pull_dictionary "${2:-}"; pull_style "${2:-}" ;;
  push) load; push_dictionary "${2:-}"; push_style "${2:-}" ;;
  sync) load; SYNCING=1; sync_dictionary; sync_style; [ -z "${CONFLICT:-}" ] || exit 3 ;;
  diff) show_diff ;;
  raw) save_raw "${2:-}" ;;
  url) load; printf '%s/dictionary.csv?key=%s&secret=%s\n' "$URL" "$KEY" "$SECRET" ;;
  *) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
