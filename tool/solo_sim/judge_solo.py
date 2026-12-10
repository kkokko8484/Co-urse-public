"""solo_sim_main.dart 결과 판정 (2026-12-08). 사용: python -I -X utf8 tool/solo_sim/judge_solo.py <label> [--detail]

시나리오마다: 코스(칸·가게·업종·시간), 만족도(모임과 같은 계산, 0.5 미만 '조금 아쉬워요'), 엔진 규칙 검사에서 걸린 것,
장소 사이 직선거리(고른 걷는 시간 기준보다 먼 구간), 안내 문구, 다시 추천·한 칸 바꾸기 결과.
"""
import glob
import json
import os
import sys

label = sys.argv[1]
detail = '--detail' in sys.argv
here = os.path.dirname(os.path.abspath(__file__))
root = os.path.join(here, '..', '..', 'build', 'solo_sim_results', label)
sc = {s['id']: s for s in json.load(open(os.path.join(here, 'solo_scenarios.json'), encoding='utf-8'))}
# rescore_test.dart가 지금 규칙으로 다시 채점한 값이 있으면 그것을 쓴다 (카페 칸 '디저트' 표시·예산 기준 맞춤)
_rs_path = os.path.join(root, '_rescored.json')
rescored = json.load(open(_rs_path, encoding='utf-8')) if os.path.exists(_rs_path) else {}


def merged(c, extra):
    if not extra:
        return c
    out = dict(c)
    out.update({k: extra[k] for k in ['satisfaction', 'label', 'fit', 'problems']})
    return out

# 걸어서 m/분 (엔진 hopMetersFor와 같은 어림: 직선 67m/분)
MPM = 67


def show_course(c, s, walk_limit, indent='    '):
    stops = c['stops']
    line = ' → '.join(f"{x['slot']}:{x['name']}({x['cat'].split(' > ')[-1]}) {x['time']}" for x in stops)
    print(indent + line)
    legs = c['legs']
    far = []
    for i, m in enumerate(legs):
        if m < 0:
            continue
        lim = walk_limit * MPM
        if i > 0 and m > lim * 1.15 and s['transport'] == 'walk':
            far.append(f"{stops[i-1]['name']}→{stops[i]['name']} {m}m(기준 {lim}m)")
    print(f"{indent}만족도 {c['satisfaction']:.2f} {c['label']} | {c['fit']}")
    if far:
        print(f"{indent}먼 구간: {' / '.join(far)}")
    if c['problems']:
        print(f"{indent}문제: {' / '.join(c['problems'])}")
    if c.get('notice'):
        print(f"{indent}안내: {c['notice'][:160]}")
    return far


low = probs = errors = n = farn = 0
sats = []
for f in sorted(glob.glob(os.path.join(root, 'S*.json'))):
    r = json.load(open(f, encoding='utf-8'))
    s = sc[r['id']]
    n += 1
    if 'error' in r:
        errors += 1
        print(f"XX {r['id']} {s['desc']} 오류: {r['error'][:200]}")
        continue
    rs = rescored.get(r['id'], {})
    c = merged(r['course'], rs.get('course'))
    sats.append(c['satisfaction'])
    bad = c['satisfaction'] < 0.5
    low += bad
    probs += bool(c['problems'])
    flag = '!!' if bad or c['problems'] else 'ok'
    print(f"{flag} {r['id']} {s['desc']} ({r.get('seconds1', r['seconds']):.0f}초, 걷기 기준 {r['walkLimit']}분)")
    far = show_course(c, s, r['walkLimit'])
    farn += bool(far)
    if detail:
        print(f"    제목: {c['header']} | 소개: {c['summary'][:120]}")
        for x in c['stops']:
            print(f"      {x['slot']} {x['name']}: {x['verified'][:110]} | 이유: {x['reason'][:110]}")
    if r.get('again'):
        a = merged(r['again'], rs.get('again'))
        same = [x['name'] for x in a['stops'] if x['name'] in {y['name'] for y in c['stops']}]
        print(f"    다시 추천: {'겹침 ' + ','.join(same) if same else '모두 새 곳'}")
        show_course(a, s, r['walkLimit'], indent='      ')
    if r.get('swap'):
        w = r['swap']
        print(f"    한 칸 바꾸기: {w['from']} → {w['to']}")
        if w.get('eval'):
            show_course(merged(w['eval'], rs.get('swap')), s, r['walkLimit'], indent='      ')
mean = sum(sats) / len(sats) if sats else 0
print(f"\n{n}개 중 오류 {errors}, 만족도 0.5 미만 {low}, 규칙 문제 {probs}, 먼 구간 {farn}, 평균 만족도 {mean:.2f}")
