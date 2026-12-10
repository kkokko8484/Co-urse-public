"""모임 페르소나 시나리오 만들기 → scenarios.json

설문 규칙(2026-11-26 앱 기준): 분위기는 하나만, 음식·활동은 여러 개, 중요한 것 최대 3개, 예산 하나.
"""
import json
import os

P = {
    # id: (닉네임, 취향, 메모)
    "jihoon": ("지훈", dict(foods=["일식", "양식"], moods=["고급스러운"], activities=["전시"],
                           priorities=["맛집", "분위기"], budget="3~5만원", avoid=["시끄러운 곳"]), ""),
    "minsu": ("민수", dict(foods=["한식", "분식"], moods=["캐주얼한"], activities=["게임·오락"],
                          priorities=["가성비"], budget="~1만원", avoid=["너무 비싼 곳"]), ""),
    "soyeon": ("소연", dict(foods=["샐러드", "아시아"], moods=["조용한"], activities=["산책", "독서"],
                           priorities=["분위기"], budget="1~2만원", avoid=["사람이 많은 곳"]), "고기는 별로 안 좋아해요"),
    "haneul": ("하늘", dict(foods=["중식", "한식"], moods=["활기찬"], activities=["쇼핑"],
                           priorities=["맛집"], budget="2~3만원", dietary=["갑각류", "해산물"]), ""),
    "yuna": ("유나", dict(foods=["양식"], moods=["아늑한"], activities=["체험·공방"],
                         priorities=["사진 명소"], budget="2~3만원", avoid=["술자리", "시끄러운 곳"]), "디저트 맛집 가고 싶어요"),
    "cheolsu": ("철수", dict(foods=["한식"], moods=[], activities=["공연·영화"],
                            priorities=["접근성"], budget="1~2만원", avoid=["걷는 거리가 먼 곳", "웨이팅이 긴 곳"]), ""),
    "daeun": ("다은", dict(foods=["아시아", "양식"], moods=["힙한"], activities=["전시", "쇼핑"],
                          priorities=["사진 명소", "특별한 경험"], budget="2~3만원"), ""),
    "junho": ("준호", dict(foods=["일식"], moods=["조용한"], activities=["독서"],
                          priorities=["프라이버시"], budget="2~3만원", dietary=["매운 음식"]), ""),
    "taehyun": ("태현", dict(foods=["한식", "중식"], moods=["활기찬"], activities=["게임·오락", "야경"],
                            priorities=["특별한 경험"], budget="2~3만원"), "회는 싫어요"),
    "subin": ("수빈", dict(), ""),
    "seojin": ("서진", dict(foods=["한식"], moods=["활기찬"], activities=["야경"],
                           priorities=["분위기"], budget="3~5만원"), "2차로 술 한잔 하고 싶어요"),
    "mina": ("미나", dict(foods=["한식", "일식"], moods=["아늑한"], activities=["산책"],
                         priorities=["분위기"], budget="1~2만원", dietary=["유제품", "밀가루"]), ""),
    "gyuri": ("규리", dict(foods=["아시아"], moods=["이국적인"], activities=["체험·공방"],
                          priorities=["특별한 경험"], budget="2~3만원", dietary=["고수", "견과류"]), ""),
    "woojin": ("우진", dict(foods=["양식"], moods=["조용한"], activities=["공연·영화"],
                           priorities=["프라이버시"], budget="3~5만원", avoid=["사람이 많은 곳", "웨이팅이 긴 곳"]), ""),
    "donghyun": ("동현", dict(foods=["한식", "중식"], moods=["활기찬"], activities=["게임·오락", "야경"],
                             priorities=["특별한 경험"], budget="2~3만원"), ""),
}

L = {
    "성수역": (127.05595, 37.54457), "을지로3가역": (126.99254, 37.56636), "합정역": (126.91385, 37.54950),
    "강남역": (127.02761, 37.49794), "연남동": (126.92470, 37.56060), "잠실역": (127.10007, 37.51326),
    "종로3가역": (126.99183, 37.57042), "건대입구역": (127.07018, 37.54042), "신촌역": (126.93690, 37.55513),
    "서울숲역": (127.04460, 37.54360), "홍대입구역": (126.92370, 37.55721), "망원역": (126.91010, 37.55600),
    "혜화역": (127.00184, 37.58222), "여의도역": (126.92430, 37.52160), "이태원역": (126.99450, 37.53450),
}

# (id, 장소, 날짜, 시작, 시간, 상황, 칸, 걷기, 방장, 주인공, 참여자, 설명)
G = [
    ("S01", "성수역", "2026-11-28", "18:00", 3, "가벼운 모임", [], 20, "jihoon", None, ["jihoon", "minsu"], "2명 · 미식가 vs 가성비(~1만원)"),
    ("S02", "을지로3가역", "2026-11-27", "19:00", 3, "가벼운 모임", ["식사", "술집"], 15, "seojin", None, ["seojin", "yuna"], "2명 · 술 좋아함 vs 술자리 피함"),
    ("S03", "합정역", "2026-11-28", "13:00", 4, "생일", [], 20, "soyeon", "daeun", ["soyeon", "daeun", "taehyun"], "3명 · 생일(주인공 다은)"),
    ("S04", "강남역", "2026-12-02", "19:00", 2, "가벼운 모임", [], 20, "haneul", None, ["haneul", "junho", "taehyun"], "3명 · 갑각류·해산물 / 매운 음식 / 회 싫음(메모)"),
    ("S05", "연남동", "2026-11-29", "12:00", 4, "여가 / 힐링", ["식사", "카페", "활동"], 20, "jihoon", None, ["jihoon", "soyeon", "cheolsu", "subin"], "4명 · 걷기 싫음 + 아무거나"),
    ("S06", "잠실역", "2026-11-28", "17:00", 4, "활동적인 날", ["식사", "활동", "카페"], 20, "minsu", None, ["minsu", "haneul", "yuna", "seojin"], "4명 · 섞임"),
    ("S07", "종로3가역", "2026-11-27", "18:30", 3, "가벼운 모임", [], 15, "jihoon", None, ["jihoon", "minsu", "soyeon", "haneul", "yuna"], "5명 · 취향 최대한 다양"),
    ("S08", "건대입구역", "2026-11-28", "20:00", 3, "활동적인 날", ["식사", "활동", "술집"], 15, "taehyun", None, ["taehyun", "seojin", "minsu", "cheolsu", "subin"], "5명 · 술집 포함 밤"),
    ("S09", "신촌역", "2026-11-28", "14:00", 4, "가벼운 모임", [], 20, "daeun", None, ["daeun", "jihoon", "minsu", "soyeon", "haneul", "yuna"], "6명 · 다양"),
    ("S10", "서울숲역", "2026-11-29", "11:00", 3, "생일", ["카페", "식사", "활동"], 20, "mina", "yuna", ["mina", "yuna", "gyuri", "woojin", "junho", "subin"], "6명 · 생일(주인공 유나) · 못 먹는 것 많음"),
    ("S11", "홍대입구역", "2026-11-27", "20:00", 3, "가벼운 모임", [], 20, "taehyun", None, ["taehyun", "donghyun"], "2명 · 취향 똑같음"),
    ("S12", "망원역", "2026-11-29", "15:00", 3, "가벼운 모임", [], 20, "taehyun", None, ["soyeon", "taehyun", "daeun"], "3명 · 조용한 / 활기찬 / 힙한"),
    ("S13", "혜화역", "2026-11-28", "12:00", 3, "가벼운 모임", [], 20, "mina", None, ["haneul", "mina", "junho", "gyuri"], "4명 · 못 먹는 것 8가지"),
    ("S14", "여의도역", "2026-11-27", "19:00", 3, "가벼운 모임", [], 20, "cheolsu", None, ["cheolsu", "woojin", "jihoon"], "3명 · 걷기 싫음인데 방장 20분"),
    ("S15", "이태원역", "2026-11-28", "21:00", 3, "가벼운 모임", [], 20, "seojin", None, ["seojin", "taehyun", "daeun", "minsu", "gyuri"], "5명 · 밤 9시"),
    ("S16", "강남역", "2026-11-29", "18:00", 4, "가벼운 모임", ["식사", "카페", "활동"], 20, "jihoon", None, ["minsu", "cheolsu", "woojin", "junho", "soyeon", "jihoon"], "6명 · 예산 ~1만원 + 걷기·웨이팅·매운 것"),
]


def member(pid, host):
    nick, prefs, note = P[pid]
    return {"id": pid, "nick": nick, "host": pid == host, "prefs": prefs, "note": note}


out = []
for (sid, loc, date, start, hours, situation, slots, walk, host, honoree, ids, desc) in G:
    x, y = L[loc]
    out.append({
        "id": sid, "desc": desc,
        "location": {"name": loc, "x": x, "y": y},
        "date": date, "start": start, "hours": hours, "situation": situation,
        "slots": slots, "walk": walk, "honoree": honoree,
        "members": [member(p, host) for p in ids],
    })

here = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(here, "scenarios.json"), "w", encoding="utf-8") as f:
    json.dump(out, f, ensure_ascii=False, indent=1)
print(len(out), "scenarios")
for s in out:
    print(s["id"], len(s["members"]), "명", s["desc"])
