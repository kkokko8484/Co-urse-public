"""파일럿 2차: 1차에서 최근 4주 글이 10개 이상인 곳만 다시 센다.

1차에서 드러난 문제를 고친다.
  - 검색이 느슨해서(이름을 낱말로 쪼개 찾음) 50개 × 10쪽이 며칠 만에 차는 곳은 '그 전 8주'를 못 봤다
    → 25쪽까지 보고, 그래도 84일 전까지 못 가면 '모름'으로 둔다.
  - '사무실에', '각별한'처럼 보통 낱말인 이름은 다른 글이 섞인다
    → 미리보기에 동네 이름(성수/연남)도 같이 나온 글만 따로 세서(엄격) 비율을 본다.
  - 카카오 분류로 본 프랜차이즈는 '칼국수' 같은 음식 이름까지 잡았다
    → 지점 표시를 뗀 브랜드 이름을 카카오 장소 검색에 넣어 전국 몇 곳인지 센다.
"""

import json
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pilot as p1  # noqa: E402  (같은 폴더의 1차 스크립트)

KEYWORD_URL = 'https://dapi.kakao.com/v2/local/search/keyword.json'
AREA_WORDS = {'성수카페거리': ['성수'], '연남동': ['연남', '연트럴']}
MAX_PAGES = 25
BRANCH = re.compile(r'\s*(?:\S*?(?:본점|직영점|\d+호점|점))$')


CODE = {v: k for k, v in p1.CATEGORIES.items()}


def base_name(name: str, words) -> str:
    """지점 표시와 동네 이름을 뗀 브랜드 이름. '스타벅스 성수역점' → '스타벅스', '자연도소금빵 in성수' → '자연도소금빵'"""
    n = re.sub(r'\(.*?\)|\[.*?\]', '', name).strip()
    tokens = n.split()
    if len(tokens) > 1:
        keep = [t for t in tokens if not t.endswith('점') and not any(w in t for w in words)]
        n = ' '.join(keep) if keep else tokens[0]
    else:
        n = re.sub(r'(?:본점|직영점|\d+호점)$', '', n)
    return n or name


def brand_queries(row, words):
    base = base_name(row['name'], words)
    qs = [base]
    leaf = row['category'].split('>')[-1].strip()
    # 카카오 분류 끝 단계가 이름 맨 앞에 있으면 브랜드일 수 있다 ('버거킹 플레임그라운드 성수점' → '버거킹')
    generic = {'카페', '커피전문점', '디저트카페', '테마카페', '베이커리', '제과,베이커리', '술집', '한식', '양식', '일식', '중식',
               '분식', '치킨', '피자', '햄버거', '도넛', '아이스크림', '와인바', '칵테일바', '이자카야', '실내포차'}
    if len(leaf) >= 2 and leaf not in generic and row['name'].startswith(leaf) and leaf != base:
        qs.append(leaf)
    return qs


def recount(key, place, gu, words, now, calls):
    core = p1.core_name(place['name'])
    query = f"{re.sub(r'\(.*?\)', '', place['name']).strip()} {gu}"
    since_recent, since_base = now - timedelta(days=28), now - timedelta(days=84)
    st = {'recent': 0, 'prior': 0, 'strict_recent': 0, 'strict_prior': 0, 'sponsored': 0,
          'reached_base': False, 'pages': 0, 'oldest_match': None, 'dates': []}
    for page in range(1, MAX_PAGES + 1):
        data = p1.get(key, p1.BLOG_URL, {'query': query, 'sort': 'recency', 'size': 50, 'page': page})
        calls.append(1)
        st['pages'] = page
        docs = data.get('documents') or []
        oldest = None
        for d in docs:
            try:
                dt = datetime.fromisoformat(str(d.get('datetime')))
            except ValueError:
                continue
            oldest = dt if oldest is None or dt < oldest else oldest
            if dt < since_base:
                continue
            text = p1.html_plain(f"{d.get('title', '')} {d.get('contents', '')}")
            flat = p1.squash(text)
            if not core or core not in flat:
                continue
            if p1.looks_sponsored(text):
                st['sponsored'] += 1
                continue
            strict = any(w in flat for w in words)
            st['oldest_match'] = dt.isoformat() if st['oldest_match'] is None or dt.isoformat() < st['oldest_match'] else st['oldest_match']
            st['dates'].append(dt.date().isoformat())
            if dt >= since_recent:
                st['recent'] += 1
                st['strict_recent'] += strict
            else:
                st['prior'] += 1
                st['strict_prior'] += strict
        meta = data.get('meta', {})
        if page == 1:
            st['total'] = int(meta.get('total_count') or 0)
            st['pageable'] = int(meta.get('pageable_count') or 0)
        st['scanned'] = st.get('scanned', 0) + len(docs)
        if not docs or meta.get('is_end'):
            # 검색이 끝까지 간 것인지(글이 정말 이것뿐), 볼 수 있는 한도(pageable)에서 끊긴 것인지 가른다
            truly_end = st['scanned'] >= st['total']
            st['ended'] = truly_end
            st['reached_base'] = truly_end or (oldest is not None and oldest < since_base)
            break
        if oldest is not None and oldest < since_base:
            st['reached_base'] = True
            break
        time.sleep(0.03)
    return st


def branch_count(key, brand, code, calls):
    """전국에서 이 이름으로 시작하는 같은 종류(카페·음식점) 장소 수. 첫 쪽 15곳 중 이름이 브랜드로 시작하는 비율로 보정한다."""
    params = {'query': brand, 'size': 15}
    if code in ('CE7', 'FD6'):
        params['category_group_code'] = code
    data = p1.get(key, KEYWORD_URL, params)
    calls.append(1)
    total = int(data.get('meta', {}).get('total_count') or 0)
    docs = data.get('documents') or []
    if not docs:
        return 0
    flat = p1.squash(brand)
    same = sum(1 for d in docs if p1.squash(d.get('place_name', '')).startswith(flat))
    return round(total * same / len(docs))


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    here = Path(__file__).resolve().parent
    rep = json.loads((here / 'out' / 'pilot.json').read_text(encoding='utf-8'))
    key = str(json.loads(Path(r'C:/Course Project/Course/dart_defines.json').read_text(encoding='utf-8')).get('KAKAO_REST_API_KEY', '')).strip()
    now = datetime.fromisoformat(rep['date'])
    out = {'date': rep['date'], 'areas': {}}
    for area, a in rep['areas'].items():
        words = AREA_WORDS.get(area, [])
        cands = [r for r in a['places'] if 'error' not in r and r['recent'] >= 10]
        calls = []

        def work(r):
            parts = r['address'].split()
            gu = parts[1] if len(parts) > 1 else '서울'
            st = recount(key, r, gu, words, now, calls)
            counts = {q: branch_count(key, q, CODE.get(r['group']), calls) for q in brand_queries(r, words)}
            st['brand_name'], st['branches'] = max(counts.items(), key=lambda kv: kv[1])
            return {**{k: r[k] for k in ('id', 'name', 'category', 'group', 'address', 'lat', 'lng', 'url', 'blogs_recent')}, **st}

        with ThreadPoolExecutor(max_workers=5) as pool:
            rows = list(pool.map(work, cands))
        out['areas'][area] = {'rows': rows, 'calls': len(calls), 'first_pass_places': len(a['places'])}
        print(f'[{area}] 다시 센 곳 {len(rows)} / 호출 {len(calls)}')
    (here / 'out' / 'pilot2.json').write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding='utf-8')


if __name__ == '__main__':
    main()
