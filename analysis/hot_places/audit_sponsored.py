"""상위 뜨는 곳 10곳: 협찬 표시가 '본문 어딘가'에 있는 글 비율을 잰다.
카카오 블로그 검색은 본문 전체에서 낱말을 찾으므로 '가게 이름 + 구 + 협찬 낱말'로 찾은 글을
기본 검색(이름이 든 글)과 주소(url)로 맞춰 본다. 글 내용은 저장하지 않는다."""
import json, sys
from datetime import datetime, timedelta
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, '.')
import pilot as p1
sys.stdout.reconfigure(encoding='utf-8')
key = json.load(open(r'C:/Course Project/Course/dart_defines.json', encoding='utf-8'))['KAKAO_REST_API_KEY'].strip()
summary = json.load(open('out/summary.json', encoding='utf-8'))
now = datetime.fromisoformat(json.load(open('out/pilot2.json', encoding='utf-8'))['date'])
r28, r84 = now - timedelta(days=28), now - timedelta(days=84)
CLEAR = ['원고료', '소정의', '업체로부터', '제공받아', '제공받았', '체험단', '서포터즈', '무상으로']   # 협찬일 때만 쓰는 말
OTHER = ['협찬', '내돈내산']  # '협찬 아님'처럼 반대로도 쓰는 말 → 따로 센다

def collect(query, core, need_name):
    out = {}
    for page in range(1, 16):
        d = p1.get(key, p1.BLOG_URL, {'query': query, 'sort': 'recency', 'size': 50, 'page': page})
        docs = d.get('documents') or []
        oldest = None
        for x in docs:
            dt = datetime.fromisoformat(x['datetime'])
            oldest = dt if oldest is None or dt < oldest else oldest
            if dt < r84:
                continue
            if need_name and core not in p1.squash(p1.html_plain(x['title'] + ' ' + x['contents'])):
                continue
            out[x['url']] = dt
        if not docs or d['meta'].get('is_end') or (oldest and oldest < r84):
            break
    return out

def audit(row):
    name = row['name']; gu = row['address'].split()[1]
    q = f'{name} {gu}'; core = p1.core_name(name)
    base = collect(q, core, True)
    hits = {t: set(collect(f'{q} {t}', core, False)) & set(base) for t in CLEAR + OTHER}
    clear_any = set().union(*(hits[t] for t in CLEAR))
    res = {'name': name}
    for win, lo, hi in (('recent', r28, now + timedelta(days=1)), ('prior', r84, r28)):
        ids = {u for u, dt in base.items() if lo <= dt < hi}
        res[win] = {'n': len(ids), 'clear': len(ids & clear_any), 'hyeopchan': len(ids & hits['협찬']), 'naedon': len(ids & hits['내돈내산'])}
    res['by_term'] = {t: len(hits[t]) for t in CLEAR + OTHER}
    return res

rows = [r for a in summary.values() for r in a['rising_top'][:5]]
with ThreadPoolExecutor(max_workers=4) as pool:
    results = list(pool.map(audit, rows))
json.dump(results, open('out/audit.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
tot = {'recent': [0, 0, 0, 0], 'prior': [0, 0, 0, 0]}
for r in results:
    a, b = r['recent'], r['prior']
    for w, v in (('recent', a), ('prior', b)):
        tot[w][0] += v['n']; tot[w][1] += v['clear']; tot[w][2] += v['hyeopchan']; tot[w][3] += v['naedon']
    pa = a['clear'] / max(1, a['n']); pb = b['clear'] / max(1, b['n'])
    org_growth = ((a['n'] - a['clear']) / max(1, a['n'])) and (a['n'] - a['clear']) / max(0.5, (b['n'] - b['clear']) / 2)
    print(f"{r['name']}: 최근4주 {a['n']}개 중 협찬표시 {a['clear']} ({pa:.0%}) · '협찬' 낱말 {a['hyeopchan']} · 내돈내산 {a['naedon']} | 그전8주 {b['n']}개 중 협찬표시 {b['clear']} ({pb:.0%}) | 전체 배수 {a['n']/max(0.5,b['n']/2):.1f} → 협찬 뺀 배수 {org_growth:.1f}")
for w, v in tot.items():
    print(f"[합계 {w}] 글 {v[0]} · 협찬 표시(분명한 말) {v[1]} ({v[1]/max(1,v[0]):.0%}) · '협찬' 낱말 {v[2]} ({v[2]/max(1,v[0]):.0%}) · 내돈내산 {v[3]} ({v[3]/max(1,v[0]):.0%})")
