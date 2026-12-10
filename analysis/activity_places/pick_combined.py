"""세 곳의 후보를 합쳐서 역마다 활동 3곳을 골라 본다. 앱에는 넣지 않는 시험용.

후보 (역에서 걸어서 20분 = 직선 1,031m 안):
  1. 공공 목록 장소 (results/hot_places.csv)
  2. 지금 앱의 기본 활동 검색어(가볼만한곳·전시회·공원)로 카카오에서 나오는 곳
  3. 일상 놀거리 (영화관·방탈출·보드게임카페·볼링장·코인노래방·오락실·클라이밍·팝업스토어)

거르기:
  - 번화가 자체, 동네 이름만 있는 곳('여의도', '대학로', '연남동'): 장소가 아니라 동네라서
  - 먹자골목·맛집거리·카지노·동상 같은 활동이 아닌 곳, 카페·음식점
  - 이름이 흔한 단어라 다른 글까지 걸리는 곳('비전', '전시공간', '율곡로'):
    "이름 + 역 이름"으로 다시 찾아, 역 이름이 같이 나온 글만 센다
  - 같은 곳의 다른 이름('롯데월드'/'롯데월드 어드벤처')은 300m 안이면 하나로
고르기: 화제성(최근 90일 블로그 글 수) 순으로, 종류가 겹치지 않게 3곳

    analysis/.venv/Scripts/python -I analysis/activity_places/pick_combined.py --raw "C:/Course Project/activity_data/raw"
"""

import argparse
import json
import re
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path

import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent))  # 같은 폴더의 우리 코드
import analyze_places as ap  # noqa: E402
import blog_buzz as bb  # noqa: E402
import pick_activities as pa  # noqa: E402

# 이름 끝이 이런 말이면 무엇인지 분명해서 흔한 단어로 보지 않는다
CLEAR_SUFFIX = re.compile(r'(공원|시장|궁|사|관|센터|몰|백화점|극장|거리|길|숲|호수|타워|역|점|산|천|강|광장|아트|홀|씨어터|'
                          r'갤러리|미술관|박물관|스토어|골목|마을|단길|로데오|카페거리|팝업|플라자|스퀘어|월드|랜드|아쿠아리움)$')
AREA_ONLY = re.compile(r'(거리|길|골목|마을|단길|로데오|로드|시장|숲|공원|광장|카페거리)$')  # 동네 이름 중 이 끝말이면 걸을 곳
AREA_NAME = re.compile(r'관광특구|중심지|·')  # 121장소의 넓은 영역 이름 ('홍대 관광특구', '잠실롯데타워·석촌호수')
# 활동이 아닌 분류 (카카오 분류 마지막 칸). '방탈출카페'·'보드카페'는 활동이라 '카페' 하나만 거른다
NOT_ACTIVITY = re.compile(r'먹자골목|맛집|음식|카지노|동상|골프|술집|호프|주점|식당|커피|디저트|베이커리|^카페$')
STATION_ALIAS = {'홍대입구': '홍대', '건대입구': '건대'}
KIND_OF_CATEGORY = [
    (re.compile(r'카페거리|테마거리|거리|골목|상점가'), '거리·동네'),
    (re.compile(r'공원|하천|호수|숲|산|연못|강|생태'), '공원·자연'),
    (re.compile(r'고궁|궁|문화유적|성곽|산성|사당'), '고궁·역사'),
    (re.compile(r'미술관|전시관|박물관|갤러리|문화시설'), '전시·미술관'),
    (re.compile(r'테마파크|동물원|아쿠아리움|전망대'), '전망·테마'),
    (re.compile(r'백화점|쇼핑몰|복합'), '쇼핑몰·거리'),
]


def kind_of_category(category: str) -> str:
    for pattern, kind in KIND_OF_CATEGORY:
        if pattern.search(category):
            return kind
    return '관광지'


def looks_generic(name: str) -> bool:
    core = bb.core_of(name)
    return len(core) <= 4 and not CLEAR_SUFFIX.search(bb.query_name(name).replace(' ', ''))


def strict_buzz(key: str, name: str, area: str, since: datetime) -> dict:
    """'이름 + 역 이름'으로 찾아, 이름과 역 이름이 같이 나온 최근 글만 센다 (흔한 단어 이름용)"""
    core, area_core = bb.core_of(name), bb.core_of(area)
    query = f'{bb.query_name(name)} {area}'
    recent, pages = 0, 0
    for page in range(1, bb.MAX_PAGES + 1):
        data = bb.search(key, query, page)
        pages += 1
        docs = data.get('documents') or []
        oldest = None
        for d in docs:
            try:
                dt = datetime.fromisoformat(str(d.get('datetime')))
            except ValueError:
                continue
            oldest = dt if oldest is None or dt < oldest else oldest
            text = bb.plain(f"{d.get('title', '')} {d.get('contents', '')}")
            if dt >= since and core in text and area_core in text:
                recent += 1
        if not docs or data.get('meta', {}).get('is_end') or (oldest is not None and oldest < since):
            break
        time.sleep(0.05)
    return {'recent90': recent, 'est90': recent, 'pages': pages}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--raw', required=True, type=Path)
    parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parent / 'results')
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')
    repo = Path(__file__).resolve().parents[2]
    key = bb.kakao_key(repo)
    since = datetime.now(bb.KST) - timedelta(days=bb.DAYS)

    cache_path = args.raw / 'blog_buzz_cache.jsonl'
    cache = {}
    if cache_path.exists():
        for line in cache_path.read_text(encoding='utf-8').splitlines():
            item = json.loads(line)
            cache[item['id']] = item

    def remember(pid: str, result: dict) -> dict:
        cache[pid] = {'id': pid, **result}
        with cache_path.open('a', encoding='utf-8') as f:
            f.write(json.dumps(cache[pid], ensure_ascii=False) + '\n')
        return cache[pid]

    def count(name, gu, lat, lng) -> int:
        pid = f"{bb.query_of(name, gu)}@{lat:.4f},{lng:.4f}"
        if pid not in cache:
            remember(pid, bb.buzz(key, name, gu, since))
        return int(cache[pid]['est90'])

    def count_strict(name, area, lat, lng) -> int:
        pid = f"strict:{bb.query_name(name)} {area}@{lat:.4f},{lng:.4f}"
        if pid not in cache:
            remember(pid, strict_buzz(key, name, area, since))
        return int(cache[pid]['est90'])

    hot = pd.read_csv(args.out / 'hot_places.csv', encoding='utf-8-sig')
    stations = ap.load_stations(args.raw).set_index('name')
    lines = ['# 세 곳 후보를 합쳐 고른 활동 (시험, 앱에는 넣지 않음, 자동 생성)', '',
             f'기준일 {datetime.now(bb.KST):%Y-%m-%d}. 숫자는 카카오 블로그 최근 90일 글 수(500개 넘으면 추정, '
             '흔한 이름은 역 이름이 같이 나온 글만). 후보는 걸어서 20분(직선 1,031m) 안.', '',
             '출처: 공공 = 공공데이터 목록, 앱 검색 = 지금 앱 기본 검색어(가볼만한곳·전시회·공원), 일상 = 일상 놀거리 검색', '']
    summary = []
    for st in pa.STATIONS:
        if st not in stations.index:
            continue
        s = stations.loc[st]
        cands = []
        d = ap.haversine_m(s['lat'], s['lng'], hot['lat'].to_numpy(), hot['lng'].to_numpy())
        for (_, r), dist in zip(hot.iterrows(), d):
            if dist > ap.WALK_20 or r['kind'] == '번화가':
                continue
            cands.append({'name': r['name'], 'kind': r['kind'], 'lat': r['lat'], 'lng': r['lng'], 'gu': r['gu'],
                          'dist': int(dist), 'buzz': int(r['recent90']), 'from': '공공', 'category': ''})
        for group, queries in (('앱 검색', pa.APP_DEFAULT), ('일상', pa.EVERYDAY)):
            for qword in queries:
                for doc in pa.local_search(key, qword, s['lat'], s['lng'])[:pa.PER_QUERY]:
                    name = doc.get('place_name', '')
                    category = doc.get('category_name', '')
                    lat, lng = float(doc['y']), float(doc['x'])
                    gu = ap.gu_of(doc.get('address_name'))
                    kind = qword if group == '일상' else kind_of_category(category.split(' > ')[-1] + ' ' + category)
                    cands.append({'name': name, 'kind': kind, 'lat': lat, 'lng': lng, 'gu': gu,
                                  'dist': int(float(doc.get('distance') or 0)), 'buzz': count(name, gu, lat, lng),
                                  'from': group, 'category': category.split(' > ')[-1]})
        c = pd.DataFrame(cands)

        # 거르기
        removed = []
        def drop(mask, why):
            removed.extend(f"{n}({why})" for n in c.loc[mask, 'name'].head(4))
            return c[~mask]
        def bare_area(n: str) -> bool:
            # '여의도', '연남동', '대학로'처럼 짧은 동네 이름만 있거나, 121장소의 넓은 영역 이름
            plain_name = bb.query_name(n).replace(' ', '')
            return bool(AREA_NAME.search(n)) or (len(bb.core_of(n)) <= 4 and not AREA_ONLY.search(plain_name))
        c = drop(c['kind'].eq('거리·동네') & c['name'].map(bare_area), '동네 이름')
        c = drop(c['category'].fillna('').str.contains(NOT_ACTIVITY) | c['name'].str.contains(r'먹자골목|맛의거리|양꼬치'), '활동 아님')
        # 흔한 이름은 역 이름과 같이 나온 글만 다시 센다
        generic = c['name'].map(looks_generic)
        area = STATION_ALIAS.get(st, st)  # 글에서 흔히 쓰는 동네 이름
        for i in c[generic].index:
            c.at[i, 'buzz'] = count_strict(c.at[i, 'name'], area, c.at[i, 'lat'], c.at[i, 'lng'])
            c.at[i, 'name'] = f"{c.at[i, 'name']}*"
        # 같은 곳 다른 이름 합치기 (화제성 높은 쪽만)
        c = c.sort_values('buzz', ascending=False).reset_index(drop=True)
        keep = []
        for i, r in c.iterrows():
            ki = ap.norm_name(r['name'].rstrip('*'))
            dup = False
            for j in keep:
                kj = ap.norm_name(c.at[j, 'name'].rstrip('*'))
                close = ap.haversine_m(r['lat'], r['lng'], c.at[j, 'lat'], c.at[j, 'lng']) <= 300
                # 이름이 똑같으면 거리와 상관없이 같은 곳 (긴 하천·공원은 점이 여러 개로 잡힌다)
                if ki == kj or (close and (ki in kj or kj in ki)):
                    dup = True
                    break
            if not dup:
                keep.append(i)
        c = c.loc[keep]

        # 종류 겹치지 않게 3곳 (일상 놀거리는 검색어가 종류)
        picked, kinds = [], set()
        for _, r in c.iterrows():
            if r['kind'] in kinds:
                continue
            picked.append(r)
            kinds.add(r['kind'])
            if len(picked) == 3:
                break
        p = pd.DataFrame(picked)
        rest = c[~c.index.isin(p.index)].head(5)
        table = lambda df: bb.md(df[['name', 'kind', 'dist', 'buzz', 'from']].rename(
            columns={'name': '장소', 'kind': '종류', 'dist': '거리(m)', 'buzz': '90일 글', 'from': '출처'}))
        lines += [f'## {st}역', '', '**고른 3곳**', '', table(p), '', '다음 후보', '', table(rest), '',
                  f"걸러낸 예: {', '.join(removed[:8]) or '없음'}", '']
        summary.append({'역': st, '고른 3곳': ' / '.join(f"{r['name']}({int(r['buzz']):,})" for _, r in p.iterrows())})
        print(f'{st}역 끝', flush=True)

    lines = lines[:5] + ['## 한눈에', '', bb.md(pd.DataFrame(summary)), '', '`*` = 흔한 이름이라 역 이름이 같이 나온 글만 센 곳', ''] + lines[5:]
    (args.out / 'activity_picks_combined.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    print('결과: results/activity_picks_combined.md')


if __name__ == '__main__':
    main()
