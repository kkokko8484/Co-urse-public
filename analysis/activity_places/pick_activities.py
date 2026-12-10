"""화제성(최근 90일 블로그 글 수)으로 역마다 활동 장소를 골라 본다. 앱에는 넣지 않는 시험용.

후보 (역에서 걸어서 20분 = 직선 1,031m 안):
  1. 공공 목록 장소 + 번화가 (results/hot_places.csv, blog_buzz.py 결과)
  2. 일상 놀거리: 카카오 장소 검색(영화관·방탈출·보드게임카페·볼링장·코인노래방·오락실·클라이밍·팝업스토어)
비교: 지금 앱의 기본 활동 검색어(가볼만한곳·전시회·공원)로 카카오에서 먼저 나오는 곳

고르는 법: 화제성 순으로, 종류가 겹치지 않게 3곳. 동네 이름('강남', '홍대')과 번화가 자체는 장소가 아니라서 뺀다.
키는 dart_defines.json의 KAKAO_REST_API_KEY (출력하지 않는다). 글 수는 blog_buzz와 같은 캐시를 쓴다.

    analysis/.venv/Scripts/python -I analysis/activity_places/pick_activities.py --raw "C:/Course Project/activity_data/raw"
"""

import argparse
import json
import sys
import time
import urllib.parse
import urllib.request
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent))  # 같은 폴더의 우리 코드
import analyze_places as ap  # noqa: E402
import blog_buzz as bb  # noqa: E402

STATIONS = ['강남', '성수', '홍대입구', '건대입구', '잠실', '여의도', '삼성', '혜화', '합정', '사당', '신림', '노원', '수유', '천호']
EVERYDAY = ['영화관', '방탈출', '보드게임카페', '볼링장', '코인노래방', '오락실', '클라이밍', '팝업스토어']
APP_DEFAULT = ['가볼만한곳', '전시회', '공원']  # lib/services/course_api_service.dart 기본 활동 검색어 (낮)
PER_QUERY = 4
LOCAL_URL = 'https://dapi.kakao.com/v2/local/search/keyword.json'


def local_search(key: str, query: str, lat: float, lng: float):
    q = urllib.parse.urlencode({'query': query, 'x': lng, 'y': lat, 'radius': ap.WALK_20, 'sort': 'accuracy', 'size': 15})
    req = urllib.request.Request(f'{LOCAL_URL}?{q}', headers={'Authorization': f'KakaoAK {key}'})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.loads(r.read().decode('utf-8')).get('documents', [])
        except Exception:
            time.sleep(1 + attempt)
    return []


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

    hot = pd.read_csv(args.out / 'hot_places.csv', encoding='utf-8-sig')
    hot = hot[(hot['kind'] != '번화가') & (hot['name'].map(lambda n: len(bb.core_of(str(n))) > 2))]
    stations = ap.load_stations(args.raw).set_index('name')

    def count(name: str, gu, lat: float, lng: float) -> int:
        pid = f"{bb.query_of(name, gu)}@{lat:.4f},{lng:.4f}"
        if pid not in cache:
            cache[pid] = {'id': pid, **bb.buzz(key, name, gu, since)}
            with cache_path.open('a', encoding='utf-8') as f:
                f.write(json.dumps(cache[pid], ensure_ascii=False) + '\n')
        return int(cache[pid]['est90'])

    lines = ['# 화제성으로 고른 활동 (시험, 앱에는 넣지 않음, 자동 생성)', '',
             f'기준일 {datetime.now(bb.KST):%Y-%m-%d}. 숫자는 카카오 블로그 최근 90일 글 수(500개 넘으면 추정). '
             '후보는 역에서 걸어서 20분(직선 1,031m) 안. 고른 3곳은 종류가 겹치지 않게 화제성 순.', '']
    for st in STATIONS:
        if st not in stations.index:
            continue
        s = stations.loc[st]
        cands = []
        # 1. 공공 목록 장소 (이미 센 글 수)
        d = ap.haversine_m(s['lat'], s['lng'], hot['lat'].to_numpy(), hot['lng'].to_numpy())
        for (_, r), dist in zip(hot.iterrows(), d):
            if dist <= ap.WALK_20:
                cands.append({'name': r['name'], 'kind': r['kind'], 'dist': int(dist), 'buzz': int(r['recent90']), 'from': '공공 목록'})
        # 2. 일상 놀거리 / 3. 지금 앱 검색어
        app_rows = []
        for group, queries in (('일상', EVERYDAY), ('앱 검색어', APP_DEFAULT)):
            for qword in queries:
                for doc in local_search(key, qword, s['lat'], s['lng'])[:PER_QUERY]:
                    name = doc.get('place_name', '')
                    gu = ap.gu_of(doc.get('address_name'))
                    lat, lng = float(doc['y']), float(doc['x'])
                    item = {'name': name, 'kind': f'{qword}' if group == '일상' else doc.get('category_name', '').split(' > ')[-1],
                            'dist': int(float(doc.get('distance') or 0)), 'buzz': count(name, gu, lat, lng),
                            'from': group, 'query': qword}
                    (cands if group == '일상' else app_rows).append(item)
        cdf = pd.DataFrame(cands)
        cdf['key'] = cdf['name'].map(ap.norm_name)
        cdf = cdf.sort_values('buzz', ascending=False).drop_duplicates('key')
        picked, kinds = [], set()
        for _, r in cdf.iterrows():
            group_kind = r['kind'] if r['from'] == '공공 목록' else '일상'
            if group_kind in kinds and r['from'] == '공공 목록':
                continue
            if r['from'] == '일상' and sum(1 for p in picked if p['from'] == '일상') >= 1:
                continue
            picked.append(r.to_dict())
            kinds.add(group_kind)
            if len(picked) == 3:
                break
        everyday = cdf[cdf['from'] == '일상'].head(4)
        app_df = pd.DataFrame(app_rows).drop_duplicates('name') if app_rows else pd.DataFrame()

        lines += [f'## {st}역', '',
                  '**화제성으로 고른 3곳**', '',
                  bb.md(pd.DataFrame(picked)[['name', 'kind', 'dist', 'buzz', 'from']].rename(
                      columns={'name': '장소', 'kind': '종류', 'dist': '거리(m)', 'buzz': '90일 글', 'from': '출처'})), '',
                  '**일상 놀거리 화제 상위**', '',
                  bb.md(everyday[['name', 'kind', 'dist', 'buzz']].rename(
                      columns={'name': '장소', 'kind': '검색어', 'dist': '거리(m)', 'buzz': '90일 글'})) if len(everyday) else '(없음)', '']
        if len(app_df):
            lines += ['**참고: 지금 앱 기본 검색어(가볼만한곳·전시회·공원)로 카카오에서 먼저 나오는 곳**', '',
                      bb.md(app_df.head(6)[['name', 'query', 'kind', 'dist', 'buzz']].rename(
                          columns={'name': '장소', 'query': '검색어', 'kind': '분류', 'dist': '거리(m)', 'buzz': '90일 글'})), '']
        print(f'{st}역 끝', flush=True)

    (args.out / 'activity_picks.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    print('결과: results/activity_picks.md')


if __name__ == '__main__':
    main()
