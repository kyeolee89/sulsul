"""술술 앱의 전체 경로 시험: 합성 키로 켜고 끄고, 합성 음성을 마이크 자리에 넣고, 시험용 창에 들어간 글을 확인한다.

준비와 실행은 DEVELOPMENT.md의 "전체 경로 시험"을 따른다. 주의할 점:
- 단축키가 오른쪽 Option·토글 방식일 때를 기준으로 한다.
- 시험용 입력 창이 맨 앞에 있을 때만 키를 보낸다. 다른 앱에 글이 들어가지 않게 하려는 것이다.
- Option을 0.5초 안에 두 번 누르는 시험은 넣지 않는다(다른 앱의 "두 번 누르기" 단축키와 겹칠 수 있다).
- 합성한 일반 키는 술술이 "다른 프로세스가 보낸 입력"으로 보고 조합 키 판정에 쓰지 않는다. 그래서 "Option+글자" 같은 조합은 여기서 시험할 수 없다.
- 끝나면 시험용 입력 창을 닫는다.
"""
import subprocess, time, os, shutil, re, json, hashlib, sys
E = os.path.dirname(os.path.abspath(__file__))
LOG = os.path.expanduser("~/Library/Logs/Sulsul/sulsul.log")
HISTORY = os.path.expanduser("~/Library/Application Support/Sulsul/history.json")
OUT = E + "/catcher-out.txt"
CUR = E + "/current.aiff"
DONE = ["완료:", "넣을 내용 없음", "인식된 말 없음", "받아쓰기 실패", "사용자가 취소함", "녹음 취소"]

def run(*a): return subprocess.run(a, capture_output=True, text=True)
def front():
    return run(E + "/frontapp").stdout
def ensure_front():
    for _ in range(12):
        if "dev.sulsul.TestCatcher" in front(): return True
        run("open", E + "/Catcher.app", "--args", OUT); time.sleep(0.6)
    return False
def clear():
    open(OUT + ".clear", "w").close()
    for _ in range(30):
        time.sleep(0.1)
        if not os.path.exists(OUT + ".clear"): return
def text(): return open(OUT, encoding="utf-8").read() if os.path.exists(OUT) else ""
def logpos(): return os.path.getsize(LOG)
def logsince(pos):
    with open(LOG, "rb") as f:
        f.seek(pos); return f.read().decode("utf-8", "replace")
def duration(path):
    m = re.search(r"estimated duration: ([\d.]+)", run("afinfo", path).stdout)
    return float(m.group(1)) if m else 3.0
def tap(hold="0.1"): run(E + "/keytool", "tap", hold)
def wait_done(pos, count=1, timeout=18):
    start = time.time()
    while time.time() - start < timeout:
        s = logsince(pos)
        if sum(s.count(m) for m in DONE) >= count: return s
        time.sleep(0.1)
    return logsince(pos)
def clip(): return hashlib.sha1(run("pbpaste").stdout.encode()).hexdigest()[:8]
def facts(log):
    raw = re.findall(r"받아쓴 글: (.*)", log)
    total = re.findall(r"완료: 키를 뗀 뒤 (\d+)ms", log)
    polish = re.findall(r"다듬기 (\d+)ms", log)
    notes = [m for m in ["넣을 내용 없음", "인식된 말 없음", "사용자가 취소함", "녹음 취소", "다듬은 결과를 버림", "다듬기 실패", "빠른 모델 결과 사용"] if m in log]
    return raw, total, polish, notes

results = []
def record(name, spoken, log, extra=None):
    time.sleep(1.4)   # 붙여넣기와 클립보드 복원이 끝날 시간
    raw, total, polish, notes = facts(log)
    results.append(dict(name=name, spoken=spoken, heard=" / ".join(raw), inserted=text(), after_release_ms=total, polish_ms=polish,
                        notes=notes, started=log.count("녹음 시작"), clipboard_kept=(clip() == CLIP0), **(extra or {})))

def simple(name, audio, spoken, stop="tap"):
    shutil.copy(E + "/" + audio, CUR)
    if not ensure_front():
        results.append(dict(name=name, error="시험 창을 앞으로 가져오지 못해 건너뜀")); return
    clear(); time.sleep(0.3)
    pos = logpos()
    tap(); time.sleep(duration(CUR) + 0.6)
    if stop == "esc": run(E + "/keytool", "key", "53")
    else: tap()
    record(name, spoken, wait_done(pos))

CLIP0 = clip()
# 시험으로 넣은 글이 사용자의 "최근 결과"를 밀어내므로, 끝나면 시험 전 내용으로 되돌린다.
HISTORY0 = open(HISTORY, "rb").read() if os.path.exists(HISTORY) else None
mode = sys.argv[1] if len(sys.argv) > 1 else "main"
if mode == "main":
    simple("짧은 대답", "c01.aiff", "네, 알겠습니다.")
    simple("군말 + 고쳐 말하기", "c02.aiff", "어, 그러니까 내일 회의는, 음, 세 시 아니 네 시로 옮기는 걸로 하자.")
    simple("긴 말(두 문장, 10초)", "c03.aiff", "이번 스프린트에서는 대시보드 성능 개선을 먼저 하고, 그다음에 배포 파이프라인을 손보려고 합니다. 다른 의견 있으시면 오늘 퇴근 전까지 알려주세요.")
    simple("질문처럼 들리는 말", "c04.aiff", "오늘 서울 날씨 어때? 그리고 회의 자료 좀 보내줘.")
    simple("사전 용어", "c05.aiff", "울트라씽크로 지라 이슈 확인하고 디벨롭에 머지해줘.")
    simple("날짜와 시각", "c06.aiff", "회의는 다음 주 화요일 오후 두 시 반에 삼 층 회의실에서 합니다.")
    simple("숫자와 단위", "c07.aiff", "응답 시간이 삼십 퍼센트 줄었고, 평균 이백 밀리초 정도 나옵니다.")
    simple("반말", "c08.aiff", "야, 이거 내일까지 못 끝낼 것 같아. 좀 도와줘.")
    simple("영문 제품명 여러 개", "c10.aiff", "오르카에서 워크트리 하나 만들고, 클로드 코드로 깃허브 풀 리퀘스트 올려줘.")
    simple("군말만", "c09.aiff", "어... 음...")
    simple("아무 말 안 함(무음 2초)", "c11.aiff", "(무음)")
    simple("말하다 Esc로 취소", "c08.aiff", "야, 이거 내일까지… (Esc)", stop="esc")

    # 연달아 두 번: 첫 번째를 다듬는 동안 두 번째를 말한다.
    if ensure_front():
        clear(); time.sleep(0.3); pos = logpos()
        shutil.copy(E + "/c01.aiff", CUR); tap(); time.sleep(duration(CUR) + 0.6); tap()
        shutil.copy(E + "/c08.aiff", CUR); time.sleep(0.6)
        tap(); time.sleep(duration(CUR) + 0.6); tap()
        record("연달아 두 번", "네, 알겠습니다. → 야, 이거 내일까지 못 끝낼 것 같아. 좀 도와줘.", wait_done(pos, count=2))

    # 단축키로 치면 안 되는 입력
    shutil.copy(E + "/c01.aiff", CUR); ensure_front(); clear(); pos = logpos()
    run(E + "/keytool", "combo", "0.3"); time.sleep(1.0)
    tap("1.0"); time.sleep(1.0)
    log = logsince(pos)
    results.append(dict(name="조합 키(Option+Shift)와 1초 길게 누름", started=log.count("녹음 시작"), inserted=text(), expect="녹음이 시작되지 않아야 함"))

    # 쉬고 있을 때 친 글자는 그대로 입력돼야 한다. (입력기에 따라 글자가 달라지므로 개수만 본다.)
    ensure_front(); clear(); pos = logpos()
    for _ in range(3):
        run(E + "/keytool", "key", "0"); time.sleep(0.2)
    time.sleep(0.5)
    results.append(dict(name="일반 키 입력 통과", started=logsince(pos).count("녹음 시작"), inserted=text(), expect="글자 3개가 그대로 입력돼야 함"))

elif mode == "nopolish":
    simple("다듬기 끔: 사전 치환만", "c05.aiff", "울트라씽크로 지라 이슈 확인하고 디벨롭에 머지해줘.")

run("pkill", "-x", "Catcher")
if HISTORY0 is not None:
    open(HISTORY, "wb").write(HISTORY0)
elif os.path.exists(HISTORY):
    os.remove(HISTORY)
json.dump(results, open(E + f"/results-{mode}.json", "w"), ensure_ascii=False, indent=1)
for r in results:
    print("■", r["name"])
    for k in ("spoken", "heard", "inserted", "after_release_ms", "polish_ms", "notes", "started", "clipboard_kept", "expect", "error"):
        if k in r and r[k] not in ("", [], None): print(f"   {k}: {r[k]!r}")
