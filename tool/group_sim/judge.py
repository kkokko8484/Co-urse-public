"""모임 시나리오 결과 판정 → 요약 표 + 문제 목록 (UTF-8 출력)

사용: python -I -X utf8 judge.py <label> [--detail]
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
label = sys.argv[1] if len(sys.argv) > 1 else "run"
detail = "--detail" in sys.argv
scen = {s["id"]: s for s in json.load(open(os.path.join(HERE, "scenarios.json"), encoding="utf-8"))}
RESULTS_ROOT = os.path.normpath(os.path.join(HERE, "..", "..", "build", "group_sim_results"))
rdir = os.path.join(RESULTS_ROOT, label)

# 못 먹는 것: 앱 기준(주메뉴 업종) + 판정용으로 조금 넓게
DIET = {
    "갑각류": ["대게", "꽃게", "킹크랩", "랍스터", "새우", "게장", "크랩"],
    "해산물": ["해물", "생선", "조개", "대게", "랍스터", "장어", "아귀", "복어", "횟집", "초밥", "해산물", "수산", "굴", "오징어", "낙지", "쭈꾸미", "스시", "물회", "회"],
    "회·날것": ["횟집", "초밥", "육회", "사시미", "스시", "물회"],
    "매운 음식": ["마라", "떡볶이", "닭발", "쭈꾸미", "낙지", "불닭", "짬뽕", "매운", "엽떡", "훠궈"],
    "밀가루": ["제과", "베이커리", "도넛", "와플", "칼국수", "라면", "우동", "수제비", "만두", "피자", "파스타", "이탈리안", "햄버거", "빵", "국수", "돈까스,우동"],
    "유제품": ["아이스크림", "젤라또", "치즈", "요거트", "빙수", "케이크"],
    "고수": ["동남아음식", "베트남음식", "태국음식", "멕시칸", "쌀국수"],
    "견과류": [],
}
NOISY = ["노래방", "오락실", "클럽", "호프", "포장마차", "PC방", "볼링", "펍"]
BAR = ["술집", "호프", "포장마차", "이자카야", "와인바", "칵테일바", "요리주점", "주점", "펍", "바"]
ACT = {
    "전시": ["미술관", "갤러리", "전시", "박물관", "기념관", "아트"],
    "산책": ["공원", "산책", "숲", "거리", "길", "광장", "천", "한강"],
    "쇼핑": ["쇼핑", "백화점", "몰", "소품", "편집숍", "시장", "아울렛", "상가", "거리"],
    "체험·공방": ["공방", "체험", "클래스", "만들기", "향수", "도자기", "원데이"],
    "게임·오락": ["오락", "게임", "보드", "방탈출", "볼링", "VR", "노래", "당구", "탁구", "PC", "인형뽑기", "포켓볼", "다트"],
    "야경": ["전망", "야경", "타워", "루프탑", "한강", "공원", "다리", "스카이"],
    "독서": ["서점", "북카페", "도서관", "책", "북"],
    "공연·영화": ["영화", "CGV", "메가박스", "롯데시네마", "극장", "공연", "아트홀", "씨어터", "소극장", "콘서트"],
}
FOODKW = {
    "한식": ["한식", "한정식", "국밥", "고기", "삼겹", "갈비", "찌개", "냉면", "백반", "곰탕", "육류", "닭", "보쌈", "족발", "순대", "감자탕", "칼국수", "비빔밥"],
    "양식": ["양식", "이탈리안", "파스타", "스테이크", "피자", "프랑스", "브런치", "햄버거", "레스토랑", "멕시칸"],
    "일식": ["일식", "초밥", "스시", "라멘", "돈까스", "우동", "이자카야", "덮밥", "텐동", "오마카세", "카레", "소바", "규카츠"],
    "중식": ["중식", "중국", "짜장", "짬뽕", "마라", "딤섬", "양꼬치", "훠궈"],
    "분식": ["분식", "떡볶이", "김밥", "라면"],
    "아시아": ["아시아", "베트남", "태국", "인도", "쌀국수", "동남아", "대만", "네팔", "중동"],
    "샐러드": ["샐러드", "비건", "포케", "샌드위치", "브런치"],
}
TITLE_KW = ["전시", "갤러리", "미술", "오락", "게임", "보드", "방탈출", "볼링", "산책", "공원", "야경", "쇼핑", "공방", "체험", "영화", "공연", "서점", "책",
            "술", "와인", "칵테일", "맥주", "디저트", "케이크", "브런치", "파스타", "스테이크", "초밥", "라멘", "고기", "한식", "일식", "양식", "중식", "분식", "카페"]


def text_of(stop):
    return f"{stop['name']} {stop['info']} {stop.get('foodType') or ''}"


def has(words, text):
    return [w for w in words if w and w in text]


problems = []  # (scenario, level, message)
rows = []


def add(sid, level, msg):
    problems.append((sid, level, msg))


for sid in sorted(scen):
    path = os.path.join(rdir, f"{sid}.json")
    if not os.path.exists(path):
        continue
    s = scen[sid]
    r = json.load(open(path, encoding="utf-8"))
    nick = {m["id"]: m["nick"] for m in s["members"]}
    prefs = {m["id"]: m["prefs"] for m in s["members"]}
    notes = {m["id"]: m.get("note", "") for m in s["members"]}
    if r.get("error"):
        add(sid, "높음", f"오류: {r['error']}")
        rows.append((sid, len(s["members"]), r["seconds"], "오류", "", "", ""))
        continue
    cands = r["candidates"]
    merged = next((l for l in r["logs"] if l.startswith("[모임 취향 합치기]")), "")
    plan = next((l for l in r["logs"] if l.startswith("[모임 기획]")), "")
    fail_logs = [l for l in r["logs"] if re.search(r"AI .*실패", l) and not l.startswith("[모임")]
    for l in fail_logs[:3]:
        add(sid, "중간", f"AI 실패 기록: {l[:120]}")

    # 사람별 최고 만족도, 코스별 최저
    best_of = {u: max(c["satisfaction"].get(u, 0) for c in cands) for u in nick}
    mins = {c["id"]: min(c["satisfaction"].values()) for c in cands}
    avgs = {c["id"]: sum(c["satisfaction"].values()) / len(c["satisfaction"]) for c in cands}
    crit = {c["id"]: c["criterion"] for c in cands}
    all_id = next((c["id"] for c in cands if c["criterion"] == "모두의 취향"), None)
    fairest = max(cands, key=lambda c: (mins[c["id"]], avgs[c["id"]]))["id"]
    if all_id and mins[all_id] + 1e-9 < mins[fairest]:
        add(sid, "높음", f"'모두의 취향'({all_id}) 최저 만족도 {mins[all_id]:.2f} < {fairest}({crit[fairest]}) {mins[fairest]:.2f}")
    for u, b in best_of.items():
        if b < 0.5:
            add(sid, "높음", f"{nick[u]}: 세 후보 모두 만족도 0.5 미만 (최고 {b:.2f})")

    # 주인공
    hon = s.get("honoree")
    if hon:
        hb = next((c for c in cands if c["criterion"] == "주인공 맞춤"), None)
        if hb:
            hs = hb["satisfaction"].get(hon, 0)
            others = max(c["satisfaction"].get(hon, 0) for c in cands)
            if hs + 1e-9 < others:
                add(sid, "중간", f"주인공 맞춤({hb['id']})에서 주인공 {nick[hon]} {hs:.2f} < 다른 후보 최고 {others:.2f}")

    names = {}
    for c in cands:
        stops = c["stops"]
        slots = [st["category"] for st in stops]
        for st in stops:
            names.setdefault(st["name"], []).append(c["id"])
        whole = " ".join(text_of(st) for st in stops)
        # 못 먹는 것
        for u, p in prefs.items():
            for d in p.get("dietary", []):
                for st in stops:
                    if st["category"] in ("식사", "카페", "디저트", "술집"):
                        hit = has(DIET.get(d, []), text_of(st))
                        if hit:
                            add(sid, "높음", f"{c['id']} {nick[u]} 못 먹는 것 '{d}' ↔ {st['name']} ({st['info']}) [{','.join(hit)}]")
            for a in p.get("avoid", []):
                if a == "술자리":
                    for st in stops:
                        if st["category"] == "술집" or has(["술집", "호프", "포장마차", "이자카야", "와인바", "칵테일바", "요리주점"], st["info"]):
                            add(sid, "높음", f"{c['id']} {nick[u]} 술자리 피함 ↔ {st['name']} ({st['info']})")
                if a == "시끄러운 곳":
                    for st in stops:
                        hit = has(NOISY, text_of(st))
                        if hit:
                            add(sid, "중간", f"{c['id']} {nick[u]} 시끄러운 곳 피함 ↔ {st['name']} ({st['info']}) — 주의 표시 {'있음' if c['cautions'] else '없음'}")
                if a in ("웨이팅이 긴 곳", "사람이 많은 곳"):
                    for st in stops:
                        if "웨이팅" in st.get("verified", ""):
                            add(sid, "중간", f"{c['id']} {nick[u]} {a} 피함 ↔ {st['name']} ({st['verified']})")
                if a == "너무 비싼 곳":
                    for st in stops:
                        if has(["비싼 편", "매우 비쌈", "아주 비쌈"], st.get("verified", "")):
                            add(sid, "중간", f"{c['id']} {nick[u]} 너무 비싼 곳 피함 ↔ {st['name']} ({st['verified']})")
        # 예산 (가장 낮은 사람)
        for st in stops:
            if "예산보다 비쌀 수 있음" in st.get("verified", ""):
                add(sid, "낮음", f"{c['id']} 예산 초과 가능: {st['name']} ({st['verified']})")
        # 칸 빠짐·안내
        if c.get("slotNote"):
            add(sid, "중간", f"{c['id']} 빠진 칸: {c['slotNote']}")
        if not c.get("aiGenerated"):
            add(sid, "중간", f"{c['id']} AI 기획 실패로 점수 계산 코스")
        # 제목·소개가 코스에 없는 것을 말하는지
        tt = f"{c['title']} {c['summary']}".replace("산책", "산_책")
        for kw in has(TITLE_KW, tt):
            if kw not in whole and not any(kw in st["name"] for st in stops):
                # 느슨하게: 업종 단어와 연결
                related = {"전시": ["미술", "갤러리", "박물"], "오락": ["오락", "게임"], "게임": ["게임", "오락", "보드", "방탈출"],
                           "보드": ["보드"], "산책": ["공원", "숲", "길", "거리"], "카페": ["카페", "커피", "디저트"], "디저트": ["디저트", "케이크", "베이커리", "카페"],
                           "술": ["술", "호프", "바", "주점", "포차", "이자카야"], "고기": ["고기", "갈비", "삼겹", "육류"],
                           "책": ["서점", "북", "책", "문고"], "야경": ["전망", "야경", "루프탑", "타워", "거리", "길"],
                           "쇼핑": ["백화점", "몰", "쇼핑", "소품", "상점", "편집", "시장", "아울렛", "잡화", "문구"],
                           "체험": ["공방", "체험", "방탈출", "클래스", "만들기", "VR", "보드", "퍼즐"],
                           "서점": ["서점", "문고", "책방", "북"],
                           "한식": ["한식", "국밥", "고기", "만두", "국수", "솥밥", "백반", "한정식", "찌개", "갈비", "삼겹"],
                           "분식": ["분식", "떡볶이", "김밥", "수제비", "국수"],
                           "카페": ["카페", "커피", "디저트", "베이커리", "찻집", "티"]}.get(kw, [])
                if not any(x in whole for x in related):
                    add(sid, "낮음", f"{c['id']} 제목·소개의 '{kw}'가 코스에 없음: \"{c['title']}\" / \"{c['summary']}\"")
        # 걷는 시간
        lim = s.get("walk", 20)
        if any("걷는 거리가 먼 곳" in p.get("avoid", []) for p in prefs.values()):
            lim = min(lim, 10)
        rows.append((sid, len(s["members"]), r["seconds"], c["id"], c["criterion"], " → ".join(f"{st['category']}:{st['name']}" for st in stops),
                     " ".join(f"{nick[u]}{v:.2f}" for u, v in c["satisfaction"].items()), c["walkMinutes"], lim))
    for name, ids in names.items():
        if len(ids) > 1:
            add(sid, "중간", f"같은 장소가 여러 후보에: {name} ({','.join(ids)})")
    # 사람별: 고른 음식·활동이 어느 후보에라도 들어갔나
    for u, p in prefs.items():
        foods = p.get("foods", [])
        if foods:
            hit = False
            for c in cands:
                for st in c["stops"]:
                    if st["category"] == "식사" and (st.get("foodType") in foods or any(has(FOODKW.get(f, []), st["info"] + st["name"]) for f in foods)):
                        hit = True
            if not hit:
                add(sid, "중간", f"{nick[u]}의 음식({','.join(foods)})이 세 후보 어디에도 없음")
        acts = p.get("activities", [])
        if acts and any(st["category"] == "활동" for c in cands for st in c["stops"]):
            hit = any(has(ACT.get(a, []), text_of(st)) for a in acts for c in cands for st in c["stops"] if st["category"] == "활동")
            if not hit:
                add(sid, "중간", f"{nick[u]}의 활동({','.join(acts)})이 세 후보 어디에도 없음")
    if detail:
        print(f"\n### {sid} {s['desc']} · {s['location']['name']} {s['date']} {s['start']} {s['hours']}시간 · {r['seconds']}초")
        print("  " + merged[:400])
        print("  " + plan[:900])
        for c in cands:
            print(f"  {c['id']} {c['criterion']} | {c['title']} | 최저 {mins[c['id']]:.2f} 평균 {avgs[c['id']]:.2f} | 도보 {c['walkMinutes']}분")
            print(f"     {c['summary']}")
            for st in c["stops"]:
                print(f"     - {st['category']} {st['timeRange']} {st['name']} | {st['info']} | {st.get('foodType') or ''} | {st.get('verified','')}")
            print("     만족도: " + " ".join(f"{nick[u]} {v:.2f}" for u, v in c["satisfaction"].items()))
            if c.get("reasons"):
                print("     이유: " + " / ".join(f"{nick.get(u,u)}: {t}" for u, t in c["reasons"].items()))
            if c.get("cautions"):
                print("     주의: " + " / ".join(c["cautions"]))
            if c.get("notice"):
                print("     안내: " + c["notice"])

print(f"\n## 결과 {label}: 시나리오 {len(set(r[0] for r in rows))}개")
secs = sorted({r[0]: r[2] for r in rows}.values())
if secs:
    print(f"걸린 시간 중앙 {secs[len(secs)//2]:.1f}초 · 최대 {secs[-1]:.1f}초")
lv = {}
for (_, level, _) in problems:
    lv[level] = lv.get(level, 0) + 1
print("문제 수: " + " · ".join(f"{k} {v}" for k, v in sorted(lv.items())))
for sid in sorted(scen):
    ps = [p for p in problems if p[0] == sid]
    if ps:
        print(f"\n[{sid}] {scen[sid]['desc']}")
        for (_, level, msg) in sorted(ps, key=lambda p: ["높음", "중간", "낮음"].index(p[1])):
            print(f"  ({level}) {msg}")
