#!/bin/bash
# 술술 개인 사전을 여러 Mac에서 같이 쓰도록 Cloudflare Worker(sync/worker)와 주고받는다.
#
#   scripts/sync-dictionary.sh setup           Worker 주소·키·시크릿을 키체인에 저장한다 (Mac마다 처음 한 번)
#   scripts/sync-dictionary.sh pull [--force]  서버 사전을 받아 이 Mac 사전을 바꾼다 (전 사전은 dictionary.backup.csv)
#   scripts/sync-dictionary.sh push [--force]  이 Mac 사전을 서버에 올린다 (서버는 바로 전 판을 남긴다)
#   scripts/sync-dictionary.sh diff            서버 사전과 이 Mac 사전의 차이를 본다
#   scripts/sync-dictionary.sh url             키·시크릿이 든 받기 전용 주소를 출력한다 (| pbcopy 로 복사)
#
# 마지막으로 주고받은 판을 기억해 두고, 그 뒤 반대쪽이 바뀌었으면 덮어쓰지 않고 멈춘다.
# 그럴 때는 diff 로 보고 남길 쪽을 정한 뒤 --force 를 붙인다.
set -euo pipefail

SERVICE="${SULSUL_SYNC_SERVICE:-sulsul-dictionary-sync}"   # 키체인 항목 이름. 시험할 때만 바꾼다
DIR="${SULSUL_SUPPORT_DIR:-$HOME/Library/Application Support/Sulsul}"
DICT="$DIR/dictionary.csv"
STATE="$DIR/dictionary.sync"   # 1줄: 마지막으로 주고받은 서버 판, 2줄: 그때 이 Mac 사전의 해시
TMP="$(mktemp -d -t sulsul-sync)"
trap 'rm -rf "$TMP"' EXIT

die() { printf '✖ %s\n' "$*" >&2; exit 1; }
keychain() { security find-generic-password -s "$SERVICE" -a "$1" -w 2>/dev/null; }
hash_of() { if [ -f "$1" ]; then shasum -a 256 "$1" | cut -d' ' -f1; else echo none; fi; }
entries() { echo $(( $(grep -c . "$1") - 1 )); }
saved() { if [ -f "$STATE" ]; then sed -n "${1}p" "$STATE"; fi; }
remember() { printf '%s\n%s\n' "$1" "$(hash_of "$DICT")" > "$STATE"; }

setup() {
  local url="${SULSUL_SYNC_URL:-}" key="${SULSUL_SYNC_KEY:-}" secret="${SULSUL_SYNC_SECRET:-}"
  [ -n "$url" ] || read -r -p "Worker 주소 (https://sulsul-dictionary.<하위 도메인>.workers.dev): " url
  [ -n "$key" ] || read -r -p "키: " key
  [ -n "$secret" ] || { read -r -s -p "시크릿 (입력한 글자는 보이지 않습니다): " secret; echo; }
  [ -n "$url" ] && [ -n "$key" ] && [ -n "$secret" ] || die "주소, 키, 시크릿을 모두 넣어야 합니다"
  case "$url" in https://*) ;; *) die "주소는 https:// 로 시작해야 합니다" ;; esac
  security add-generic-password -U -s "$SERVICE" -a url -w "${url%/}"
  security add-generic-password -U -s "$SERVICE" -a key -w "$key"
  security add-generic-password -U -s "$SERVICE" -a secret -w "$secret"
  rm -f "$STATE"
  echo "키체인($SERVICE)에 저장했습니다. 이어서 pull 로 서버 사전을 받거나, 처음이면 push 로 올립니다."
}

load() {
  URL="$(keychain url)" && KEY="$(keychain key)" && SECRET="$(keychain secret)" \
    || die "동기화 설정이 없습니다. 먼저 $0 setup"
}

# call <GET|PUT> [curl 옵션...] — 본문은 $TMP/body, 머리글은 $TMP/head 에 두고 HTTP 상태를 출력한다.
# 키·시크릿은 명령줄 인자로 넘기지 않는다(다른 프로세스가 ps 로 볼 수 있다).
call() {
  local method="$1"; shift
  curl -sS --max-time 20 -X "$method" -o "$TMP/body" -D "$TMP/head" -w '%{http_code}' \
    -H @<(printf 'X-Sulsul-Key: %s\nX-Sulsul-Secret: %s\n' "$KEY" "$SECRET") \
    "$@" "$URL/dictionary.csv" || die "서버에 연결하지 못했습니다: $URL"
}
version() { grep -i '^x-sulsul-version:' "$TMP/head" | tail -1 | cut -d: -f2 | tr -d ' \r'; }
http_fail() {
  [ "$2" = 401 ] && die "키나 시크릿이 맞지 않습니다. $0 setup 으로 다시 넣습니다"
  die "$1 (HTTP $2: $(head -c 200 "$TMP/body"))"
}

# 서버 사전을 $TMP/body 로 받는다. 서버에 사전이 없으면 1.
fetch() {
  local code; code="$(call GET)"
  case "$code" in
    200) head -1 "$TMP/body" | grep -q '표기' || die "받은 내용이 술술 사전 형식이 아닙니다"; return 0 ;;
    404) return 1 ;;
    *) http_fail "받지 못했습니다" "$code" ;;
  esac
}

pull() {
  load
  fetch || die "서버에 아직 사전이 없습니다. 사전이 있는 Mac에서 먼저 push 합니다"
  local remote; remote="$(version)"
  if [ "$(hash_of "$TMP/body")" = "$(hash_of "$DICT")" ]; then
    remember "$remote"; echo "이미 같습니다 ($(entries "$DICT")개 항목)"; return
  fi
  local base; base="$(saved 2)"
  if [ "${1:-}" != --force ] && [ -n "$base" ] && [ "$base" != "$(hash_of "$DICT")" ]; then
    die "이 Mac 사전이 마지막 동기화 뒤에 바뀌었습니다. 올리려면 push, 버리고 서버 것을 받으려면 pull --force (차이는 diff)"
  fi
  mkdir -p "$DIR"
  if [ -f "$DICT" ]; then cp "$DICT" "$DIR/dictionary.backup.csv"; fi
  cat "$TMP/body" > "$DICT"
  remember "$remote"
  echo "받았습니다: $(entries "$DICT")개 항목 (전 사전은 dictionary.backup.csv)"
}

push() {
  load
  [ -f "$DICT" ] || die "이 Mac에 사전이 없습니다: $DICT"
  head -1 "$DICT" | grep -q '표기' || die "사전 첫 줄이 머리글(표기,잘못 받아 적히는 말)이 아닙니다"
  if [ "${1:-}" != --force ] && [ -n "$(saved 1)" ] && [ "$(saved 2)" = "$(hash_of "$DICT")" ]; then
    echo "마지막 동기화 뒤로 바뀐 것이 없습니다 ($(entries "$DICT")개 항목)"; return
  fi
  local args=(-H 'Content-Type: text/csv; charset=utf-8' --data-binary @"$DICT")
  if [ "${1:-}" != --force ]; then args+=(-H "X-Sulsul-Base-Version: $(saved 1 | grep . || echo none)"); fi
  local code; code="$(call PUT "${args[@]}")"
  case "$code" in
    200) remember "$(version)"; echo "올렸습니다: $(entries "$DICT")개 항목" ;;
    409) die "서버 사전이 마지막 동기화 뒤에 바뀌었습니다(다른 Mac에서 올림). diff 로 보고 pull 한 뒤 다시 고치거나, 서버 것을 덮어쓰려면 push --force" ;;
    *) http_fail "올리지 못했습니다" "$code" ;;
  esac
}

show_diff() {
  load
  fetch || die "서버에 아직 사전이 없습니다"
  if diff -u --label 서버 --label "이 Mac" "$TMP/body" "$DICT"; then echo "같습니다"; fi
}

case "${1:-}" in
  setup) setup ;;
  pull) pull "${2:-}" ;;
  push) push "${2:-}" ;;
  diff) show_diff ;;
  url) load; printf '%s/dictionary.csv?key=%s&secret=%s\n' "$URL" "$KEY" "$SECRET" ;;
  *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
