"""draft_sim_main.dart 결과 판정 (2026-12-08). 사용: python -I -X utf8 tool/group_sim/judge_draft.py <label> [--detail]
모두가 만족했는지: 사람마다 만족도(0.5 미만 '조금 아쉬워요'), 이 후보로 그 사람이 받을 수 있던 최고, 주의 문구, 빠진 칸.
"""
import glob
import json
import os
import sys

label = sys.argv[1]
detail = '--detail' in sys.argv
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'build', 'group_sim_results', label)
here = os.path.dirname(os.path.abspath(__file__))
sc = {s['id']: s for name in ['demo_scenarios.json', 'demo_candidates.json'] if os.path.exists(os.path.join(here, name))
      for s in json.load(open(os.path.join(here, name), encoding='utf-8'))}
low_total = people = errors = 0
for f in sorted(glob.glob(os.path.join(root, '[DP]*.json'))):
    r = json.load(open(f, encoding='utf-8'))
    s = sc[r['id']]
    nick = {m['id']: m['nick'] for m in s['members']}
    if 'error' in r:
        errors += 1
        print(f"{r['id']} 오류: {r['error'][:120]}")
        continue
    sat = r['satisfaction']
    low = [k for k, v in sat.items() if v < 0.5]
    low_total += len(low)
    people += len(sat)
    c = r['candidate']
    stops = ' → '.join(f"{x['slot']}:{x['name']}" for x in r['course'])
    flag = '!!' if low else 'ok'
    print(f"{flag} {r['id']} {s['desc']} ({r['seconds']:.0f}초) | {stops}")
    print('    ' + ' · '.join(f"{nick[k]} {v:.2f}{'(최고 %.2f)' % r['bestFor'][k] if r['bestFor'].get(k) is not None and r['bestFor'][k] > v + 0.01 else ''}" for k, v in sat.items()))
    for k in low:
        print(f"    - {nick[k]}: {r['fit'][k]}")
    if c.get('cautions'):
        print('    주의: ' + ' / '.join(c['cautions']))
    if c.get('slotNote'):
        print('    안내: ' + c['slotNote'].replace('\n', ' / '))
    if r.get('request'):
        q = r['request']
        print(f"    요청: {q['reply'][:80]} / 찾은 곳 {[a['pool'] for a in q['added']]}")
    if r.get('merged'):
        mg = r['merged']
        print(f"    합친 뒤: {' → '.join(mg['stops'])} | " + ' · '.join(f"{nick[k]} {v:.2f}" for k, v in mg['satisfaction'].items()))
        for line in mg['results']:
            print(f"      {line}")
    if detail:
        for k, v in r['fit'].items():
            print(f"      {nick[k]}: {v}")
        for k, v in (c.get('reasons') or {}).items():
            print(f"      이유 {nick.get(k, k)}: {v}")
        for slot, ps in r['pool'].items():
            print(f"      후보 {slot} {len(ps)}: " + ', '.join(p['name'] + '(' + p['cat'].split(' > ')[-1] + ')' for p in ps))
print(f"\n0.5 미만 {low_total}/{people}명, 오류 {errors}")
