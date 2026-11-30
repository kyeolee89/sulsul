#!/usr/bin/env python3
"""Claude Code 입력 기록에서 개인 사전에 넣을 만한 용어 후보를 뽑는다.

    python3 scripts/suggest-dictionary.py                 # 최근 45일
    python3 scripts/suggest-dictionary.py --days 90
    python3 scripts/suggest-dictionary.py --dump-prompts "$TMPDIR/sulsul-prompts.json"

출력은 용어와 빈도뿐이다. 입력했던 문장은 출력하지 않는다.
입력 기록에는 붙여 넣은 키·토큰이 섞여 있을 수 있어서, 그렇게 보이는 문자열은 집계 전에 지운다.
어떤 용어를 사전에 넣을지는 이 목록을 본 사람(또는 Claude)이 INSTALL.md의 기준에 따라 정한다.
"""
import argparse
import collections
import csv
import datetime
import json
import os
import re
import sys

DICTIONARY = os.path.expanduser("~/Library/Application Support/Sulsul/dictionary.csv")

# 키·토큰으로 보이는 문자열. 알려진 접두어, 길고 숫자와 글자가 섞인 덩어리, 긴 16진수.
SECRET_PATTERNS = [
    re.compile(r"\b(?:sk|pk|rk)-[A-Za-z0-9_-]{10,}"),
    re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}"),
    re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}"),
    re.compile(r"\bxox[abprs]-[A-Za-z0-9-]{10,}"),
    re.compile(r"\bAKIA[0-9A-Z]{12,}"),
    re.compile(r"\bAIza[0-9A-Za-z_-]{20,}"),
    re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}(?:\.[A-Za-z0-9_-]+)?"),
    re.compile(r"\b[0-9a-fA-F]{12,}\b"),
]
LONG_RUN = re.compile(r"[A-Za-z0-9_+/=.\-]{20,}")

NOISE_PATTERNS = [
    re.compile(r"\[Pasted text[^\]]*\]|\[Image[^\]]*\]"),   # 붙여넣기 표시
    re.compile(r"https?://\S+"),                              # 주소
    re.compile(r"\S+@\S+\.\S+"),                              # 메일 주소
    re.compile(r"(?:~|\.{1,2})?/[\w.\-/@가-힣]+"),             # 파일 경로
    re.compile(r"`[^`]*`"),                                   # 코드 조각
]

LATIN = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:[-_.+][A-Za-z0-9]+)*")
PHRASE = re.compile(r"(?:[A-Z][A-Za-z0-9]+)(?: [A-Z][A-Za-z0-9]+){1,2}")
HANGUL = re.compile(r"[가-힣]{2,}")

# 용어일 리 없는 흔한 영어 낱말과 파일 확장자.
STOPWORDS = set("""
the a an of to in is it and or for on with this that be as at by from are was not no yes ok if else
true false null you have my me we our your can will do does did has had but so then than there here
please use using used run out up down new all any one two get set add make need want just like also
md json js ts py sh txt html css png jpg svg pdf yaml yml toml xml csv log http https www com net org io
""".split())

# 한글 낱말 끝에서 떼어 낼 조사. 긴 것부터.
PARTICLES = sorted(
    "으로부터 에서는 에게서 으로는 이라고 라고 에서 에게 으로 까지 부터 처럼 보다 하고 이랑 이나 이고 에는 에도 "
    "은 는 이 가 을 를 에 로 의 도 만 와 과 랑 나".split(),
    key=len, reverse=True,
)


def history_path(explicit):
    """입력 기록 파일을 찾는다. 다른 설정 폴더를 쓰는 환경이면 그쪽을 먼저 본다."""
    candidates = []
    if explicit:
        candidates.append(os.path.expanduser(explicit))
    if os.environ.get("CLAUDE_CONFIG_DIR"):
        candidates.append(os.path.join(os.environ["CLAUDE_CONFIG_DIR"], "history.jsonl"))
    candidates.append(os.path.expanduser("~/.claude/history.jsonl"))
    for path in candidates:
        if os.path.exists(path):
            return path
    return None


def scrub(text):
    """키·토큰, 주소, 경로, 코드 조각을 지운다."""
    for pattern in NOISE_PATTERNS + SECRET_PATTERNS:
        text = pattern.sub(" ", text)

    def drop_if_mixed(match):
        run = match.group(0)
        mixed = re.search(r"[0-9]", run) and re.search(r"[A-Za-z]", run)
        return " " if mixed or len(run) >= 32 else run

    return LONG_RUN.sub(drop_if_mixed, text)


def load_prompts(path, days):
    cutoff = (datetime.datetime.now() - datetime.timedelta(days=days)).timestamp() * 1000
    prompts = []
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if entry.get("timestamp", 0) < cutoff:
                continue
            text = entry.get("display") or ""
            if text.startswith("/") and " " not in text.strip():
                continue   # 슬래시 명령만 있는 줄
            prompts.append((entry.get("sessionId") or "", scrub(text)))
    return prompts


def strip_particle(word):
    for particle in PARTICLES:
        if len(word) > len(particle) + 1 and word.endswith(particle):
            return word[: -len(particle)]
    return word


def main():
    parser = argparse.ArgumentParser(description="Claude Code 입력 기록에서 개인 사전 후보를 뽑는다.")
    parser.add_argument("--days", type=int, default=45, help="최근 며칠을 볼지 (기본 45)")
    parser.add_argument("--history", help="입력 기록 파일 경로 (기본: Claude Code의 history.jsonl)")
    parser.add_argument("--min-sessions", type=int, default=2, help="몇 개 이상의 세션에서 쓴 용어만 보일지 (기본 2)")
    parser.add_argument("--limit", type=int, default=120, help="종류별로 몇 개까지 보일지 (기본 120)")
    parser.add_argument("--dump-prompts", metavar="FILE",
                        help="키·주소·경로를 지운 입력 문장을 JSON 배열로 저장한다. "
                             "`Sulsul --selftest replace FILE`로 사전이 엉뚱한 곳을 바꾸지 않는지 볼 때 쓰고, 끝나면 지운다.")
    args = parser.parse_args()

    path = history_path(args.history)
    if not path:
        print("입력 기록 파일(history.jsonl)을 찾지 못했습니다. --history 로 경로를 알려 주세요.", file=sys.stderr)
        return 1
    prompts = load_prompts(path, args.days)
    if not prompts:
        print(f"최근 {args.days}일 동안의 입력 기록이 없습니다. --days 를 늘려 보세요.", file=sys.stderr)
        return 1

    if args.dump_prompts:
        with open(args.dump_prompts, "w", encoding="utf-8") as handle:
            json.dump([text for _, text in prompts], handle, ensure_ascii=False)
        os.chmod(args.dump_prompts, 0o600)

    latin = collections.Counter()
    forms = collections.defaultdict(collections.Counter)
    latin_sessions = collections.defaultdict(set)
    phrases = collections.Counter()
    phrase_sessions = collections.defaultdict(set)
    korean = collections.Counter()
    korean_sessions = collections.defaultdict(set)

    for session, text in prompts:
        for match in LATIN.finditer(text):
            token = match.group(0)
            key = token.lower()
            if len(token) < 2 or len(token) > 24 or key in STOPWORDS:
                continue
            latin[key] += 1
            forms[key][token] += 1
            latin_sessions[key].add(session)
        for match in PHRASE.finditer(text):
            phrases[match.group(0)] += 1
            phrase_sessions[match.group(0)].add(session)
        for word in HANGUL.findall(text):
            base = strip_particle(word)
            korean[base] += 1
            korean_sessions[base].add(session)

    def top(counter, sessions, display=lambda key: key, minimum=args.min_sessions):
        rows = [(key, count) for key, count in counter.most_common() if len(sessions[key]) >= minimum]
        return [f"{display(key)}({count}회/{len(sessions[key])}세션)" for key, count in rows[: args.limit]]

    print(f"입력 기록: {path.replace(os.path.expanduser('~'), '~')}")
    print(f"최근 {args.days}일: 입력 {len(prompts)}건, 세션 {len({s for s, _ in prompts})}개")
    if args.dump_prompts:
        print(f"정리한 입력 문장을 저장했습니다: {args.dump_prompts} (확인이 끝나면 지우세요)")

    print("\n[영문으로 쓴 용어] 가장 자주 쓴 표기(횟수/세션 수)")
    print(", ".join(top(latin, latin_sessions, lambda key: forms[key].most_common(1)[0][0])) or "(없음)")

    print("\n[대문자로 시작하는 여러 낱말] 제품·기능 이름일 가능성이 큼")
    print(", ".join(top(phrases, phrase_sessions)) or "(없음)")

    print("\n[한글로 쓴 낱말] 외래어를 한글로 쓰는지 영문으로 쓰는지 볼 때 참고")
    print(", ".join(top(korean, korean_sessions, minimum=max(args.min_sessions, 2))) or "(없음)")

    if os.path.exists(DICTIONARY):
        try:
            # 사전 파일은 CSV이고 첫 칸이 표기다. 첫 줄은 머리글이다.
            with open(DICTIONARY, encoding="utf-8-sig", newline="") as handle:
                terms = [row[0].strip() for row in csv.reader(handle) if row and row[0].strip()]
            if terms and terms[0] in ("표기", "term"):
                terms = terms[1:]
            print(f"\n[이미 사전에 있는 표기] {len(terms)}개")
            print(", ".join(terms) or "(없음)")
        except (OSError, ValueError, csv.Error):
            print("\n[이미 사전에 있는 표기] 사전 파일을 읽지 못했습니다.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
