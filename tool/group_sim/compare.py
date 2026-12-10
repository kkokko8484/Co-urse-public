"""두 실행(예: run → after) 결과를 같은 기준으로 비교한다. 사용: python -I -X utf8 compare.py run after"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RESULTS_ROOT = os.path.normpath(os.path.join(HERE, "..", "..", "build", "group_sim_results"))
scen = {s["id"]: s for s in json.load(open(os.path.join(HERE, "scenarios.json"), encoding="utf-8"))}
NOISY = ["노래방", "오락실", "클럽", "호프", "포장마차", "볼링"]
DIET = {
    "갑각류": ["대게", "꽃게", "킹크랩", "랍스터", "새우", "크랩"],
    "해산물": ["해물", "생선", "조개", "대게", "랍스터", "장어", "횟집", "초밥", "해산물", "수산", "스시"],
    "회·날것": ["횟집", "초밥", "육회", "사시미", "스시"],
    "매운 음식": ["마라", "떡볶이", "닭발", "쭈꾸미", "낙지", "불닭", "짬뽕", "훠궈"],
    "밀가루": ["제과", "베이커리", "도넛", "와플", "칼국수", "라면", "우동", "수제비", "만두", "피자", "파스타", "이탈리안", "햄버거", "빵"],
    "유제품": ["아이스크림", "젤라또", "치즈", "요거트", "빙수"],
    "고수": ["동남아음식", "베트남음식", "태국음식", "멕시칸", "쌀국수"],
}


def metrics(label):
    out = {"시나리오": 0, "오류": 0, "AI 기획 실패 후보": 0, "'모두의 취향'이 가장 공평하지 않음": 0, "세 후보 모두 0.5 미만인 사람": 0,
           "참여자 수": 0, "A 최저 만족도 평균": [], "사람별 최고 만족도 평균": [], "사람별 최고 만족도 최저": [],
           "시끄러운 곳 피함 ↔ 시끄러운 곳 (A)": 0, "시끄러운 곳 피함 ↔ 시끄러운 곳 (전체)": 0, "못 먹는 것 ↔ 그 음식 가게": 0,
           "빠진 칸": 0, "걸린 시간": [], "균형 조정": 0}
    for sid, s in sorted(scen.items()):
        path = os.path.join(RESULTS_ROOT, label, f"{sid}.json")
        if not os.path.exists(path):
            continue
        r = json.load(open(path, encoding="utf-8"))
        out["시나리오"] += 1
        out["걸린 시간"].append(r["seconds"])
        if r.get("error"):
            out["오류"] += 1
            continue
        cands = r["candidates"]
        prefs = {m["id"]: m["prefs"] for m in s["members"]}
        out["참여자 수"] += len(prefs)
        out["균형 조정"] += sum(1 for l in r["logs"] if l.startswith("[모임 균형]"))
        mins = {c["id"]: min(c["satisfaction"].values()) for c in cands}
        avgs = {c["id"]: sum(c["satisfaction"].values()) / len(c["satisfaction"]) for c in cands}
        a = next((c for c in cands if c["criterion"] == "모두의 취향"), None)
        if a:
            out["A 최저 만족도 평균"].append(mins[a["id"]])
            if any(mins[c["id"]] > mins[a["id"]] + 1e-9 for c in cands):
                out["'모두의 취향'이 가장 공평하지 않음"] += 1
        for u in prefs:
            best = max(c["satisfaction"].get(u, 0) for c in cands)
            out["사람별 최고 만족도 평균"].append(best)
            if best < 0.5:
                out["세 후보 모두 0.5 미만인 사람"] += 1
        out["사람별 최고 만족도 최저"].append(min(max(c["satisfaction"].get(u, 0) for c in cands) for u in prefs))
        for c in cands:
            if not c.get("aiGenerated"):
                out["AI 기획 실패 후보"] += 1
            if c.get("slotNote"):
                out["빠진 칸"] += 1
            noisy_avoid = any("시끄러운 곳" in p.get("avoid", []) for p in prefs.values())
            for st in c["stops"]:
                text = f"{st['name']} {st['info']}"
                if noisy_avoid and any(w in text for w in NOISY):
                    out["시끄러운 곳 피함 ↔ 시끄러운 곳 (전체)"] += 1
                    if c["criterion"] == "모두의 취향":
                        out["시끄러운 곳 피함 ↔ 시끄러운 곳 (A)"] += 1
                if st["category"] in ("식사", "카페", "디저트", "술집"):
                    for p in prefs.values():
                        for d in p.get("dietary", []):
                            if any(w in text for w in DIET.get(d, [])):
                                out["못 먹는 것 ↔ 그 음식 가게"] += 1
    for k in ["A 최저 만족도 평균", "사람별 최고 만족도 평균", "사람별 최고 만족도 최저", "걸린 시간"]:
        v = out[k]
        out[k] = (sum(v) / len(v)) if v else 0
    return out


labels = sys.argv[1:] or ["run", "after"]
ms = [metrics(l) for l in labels]
print("| 항목 | " + " | ".join(labels) + " |")
print("|---|" + "---|" * len(labels))
for k in ms[0]:
    vals = []
    for m in ms:
        v = m[k]
        vals.append(f"{v:.2f}" if isinstance(v, float) else str(v))
    print(f"| {k} | " + " | ".join(vals) + " |")
