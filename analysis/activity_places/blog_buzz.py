"""카카오 블로그 검색으로 활동 장소마다 '요즘 화제성'(최근 90일 블로그 글 수)을 센다.

앱(lib/services/blog_activity_service.dart)과 같은 방식: "장소 이름 + 구"를 최신순으로 검색해,
최근 90일 안에 쓴 글 중 제목·미리보기에 장소 이름이 들어간 글만 센다. 앱은 첫 50개만 보지만
여기서는 인기 있는 곳을 가르려고 최대 500개(50개 × 10쪽)까지 센다.

키는 저장소의 dart_defines.json(KAKAO_REST_API_KEY)에서 읽고 출력하지 않는다.
결과는 글 수만 저장한다 (글 내용은 저장하지 않는다).

    analysis/.venv/Scripts/python -I analysis/activity_places/blog_buzz.py --raw "C:/Course Project/activity_data/raw" --travel "C:/Course Project/aihub_travel_log"
"""

import argparse
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np
import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent))  # 같은 폴더의 analyze_places.py (우리 코드)
import analyze_places as ap  # noqa: E402

URL = 'https://dapi.kakao.com/v2/search/blog'
DAYS = 90
MAX_PAGES = 10
KST = timezone(timedelta(hours=9))
STRIP = re.compile(r'[\s·\-_,.&!?:\'"/]')
EXAMPLES = ['강남', '성수', '홍대입구', '잠실', '여의도', '경복궁', '삼성', '신림', '노원', '수유', '천호']


def kakao_key(repo: Path) -> str:
    data = json.loads((repo / 'dart_defines.json').read_text(encoding='utf-8'))
    return str(data.get('KAKAO_REST_API_KEY', '')).strip()


def query_name(name: str) -> str:
    return re.sub(r'\(.*?\)|\[.*?\]', '', name).strip()


def core_of(name: str) -> str:
    base = query_name(name)
    if '·' in base:  # '신촌·이대역' → '신촌'
        base = base.split('·')[0]
    return STRIP.sub('', base).lower()


def plain(text: str) -> str:
    t = re.sub(r'<[^>]+>', '', text)
    for a, b in (('&quot;', '"'), ('&amp;', '&'), ('&lt;', '<'), ('&gt;', '>'), ('&#39;', "'")):
        t = t.replace(a, b)
    return STRIP.sub('', t).lower()


class Stop(Exception):
    pass


def search(key: str, query: str, page: int):
    q = urllib.parse.urlencode({'query': query, 'sort': 'recency', 'size': 50, 'page': page})
    req = urllib.request.Request(f'{URL}?{q}', headers={'Authorization': f'KakaoAK {key}'})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.loads(r.read().decode('utf-8'))
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                raise Stop(f'카카오 키 거절 (HTTP {e.code})')
            if e.code == 429:
                time.sleep(10 * (attempt + 1))
                continue
            if attempt == 2:
                raise Stop(f'카카오 검색 실패 (HTTP {e.code})')
        except Exception as e:
            if attempt == 2:
                raise Stop(f'카카오 검색 실패 ({type(e).__name__})')
        time.sleep(1 + attempt)
    raise Stop('카카오 검색이 계속 막힘 (429)')


def search_name(row) -> str:
    """검색에 쓸 이름. 합친 이름 중 가장 짧은 것을 쓰되, 너무 짧아 다른 글까지 걸리는 이름('상도', '오금')이면
    더 구체적인 다른 이름('상도근린공원')을 쓴다."""
    names = [n for n in str(row.get('names') or row['name']).split(' | ') if n.strip()]
    short = min(names, key=len)
    if len(core_of(short)) <= 2:
        longer = [n for n in names if len(core_of(n)) > 2 and len(n) <= 20]
        if longer:
            return min(longer, key=len)
    return short


def query_of(name: str, gu) -> str:
    gu = None if gu is None or (isinstance(gu, float) and np.isnan(gu)) or str(gu) in ('', 'nan') else str(gu)
    return f'{query_name(name)} {gu}' if gu else f'{query_name(name)} 서울'


def buzz(key: str, name: str, gu, since: datetime) -> dict:
    core = core_of(name)
    query = query_of(name, gu)
    recent, total, pages, capped, oldest_all = 0, 0, 0, False, None
    for page in range(1, MAX_PAGES + 1):
        data = search(key, query, page)
        pages += 1
        meta = data.get('meta', {})
        if page == 1:
            total = int(meta.get('total_count') or 0)
        docs = data.get('documents') or []
        oldest = None
        for d in docs:
            try:
                dt = datetime.fromisoformat(str(d.get('datetime')))
            except ValueError:
                continue
            oldest = dt if oldest is None or dt < oldest else oldest
            if dt >= since and core and core in plain(f"{d.get('title', '')} {d.get('contents', '')}"):
                recent += 1
        if oldest is not None:
            oldest_all = oldest if oldest_all is None or oldest < oldest_all else oldest_all
        if not docs or meta.get('is_end') or (oldest is not None and oldest < since):
            break
        if page == MAX_PAGES:
            capped = True
        time.sleep(0.05)
    est = recent
    if capped and oldest_all is not None:
        # 500개가 며칠 동안 쌓였는지로 90일 글 수를 추정한다. 검색 결과 전체 수보다 클 수는 없다.
        span = max((datetime.now(KST) - oldest_all).total_seconds() / 86400, 1)
        est = round(recent * DAYS / span)
        if total:
            est = max(recent, min(est, total))
    return {'recent90': recent, 'est90': est, 'total': total, 'pages': pages, 'capped': capped}


def md(df: pd.DataFrame) -> str:
    cols = [str(c) for c in df.columns]
    lines = ['| ' + ' | '.join(cols) + ' |', '|' + '---|' * len(cols)]
    for _, row in df.iterrows():
        lines.append('| ' + ' | '.join('' if pd.isna(x) else str(x) for x in row.tolist()) + ' |')
    return '\n'.join(lines)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--raw', required=True, type=Path)
    parser.add_argument('--travel', type=Path)
    parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parent / 'results')
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')
    repo = Path(__file__).resolve().parents[2]

    rows, areas = ap.collect_places(args.raw, args.travel, extra=True)
    ap.areas_for_merge.extend(areas)
    pool = ap.merge_places(rows)
    print(f'장소 {len(pool):,}곳의 블로그 글을 셉니다.', flush=True)

    key = kakao_key(repo)
    if not key:
        print('dart_defines.json에 KAKAO_REST_API_KEY가 없어요.')
        return
    since = datetime.now(KST) - timedelta(days=DAYS)
    cache_path = args.raw / 'blog_buzz_cache.jsonl'
    cache = {}
    if cache_path.exists():
        for line in cache_path.read_text(encoding='utf-8').splitlines():
            item = json.loads(line)
            cache[item['id']] = item
    calls = 0
    try:
        with cache_path.open('a', encoding='utf-8') as f:
            # 첫 실행(키 = 이름@좌표) 결과 중 검색어가 그대로인 곳은 새 키(검색어@좌표)로 옮겨 다시 부르지 않는다.
            # 구 이름이 없던 곳은 검색어에 'nan'이 붙었던 버그가 있어 다시 센다.
            moved = 0
            for _, r in pool.iterrows():
                qname = search_name(r)
                query = query_of(qname, r['gu'])
                new = f"{query}@{r['lat']:.4f},{r['lng']:.4f}"
                old = f"{r['name']}@{r['lat']:.4f},{r['lng']:.4f}"
                if new in cache or old not in cache or qname != r['name'] or query.endswith(' 서울'):
                    continue
                item = dict(cache[old], id=new)
                if item.get('total'):
                    item['est90'] = max(item['recent90'], min(item.get('est90', item['recent90']), item['total']))
                cache[new] = item
                f.write(json.dumps(item, ensure_ascii=False) + '\n')
                moved += 1
            print(f'지난 결과 {moved:,}곳은 그대로 쓰고, 나머지만 다시 셉니다.', flush=True)
            for i, r in pool.iterrows():
                qname = search_name(r)
                pid = f"{query_of(qname, r['gu'])}@{r['lat']:.4f},{r['lng']:.4f}"  # 검색어가 바뀌면 다시 센다
                if pid in cache:
                    continue
                result = buzz(key, qname, r['gu'], since)
                calls += result['pages']
                item = {'id': pid, **result}
                cache[pid] = item
                f.write(json.dumps(item, ensure_ascii=False) + '\n')
                if len(cache) % 100 == 0:
                    f.flush()
                    print(f'  {len(cache):,}곳 끝 (이번 호출 {calls:,}번)', flush=True)
    except Stop as e:
        print(f'멈춤: {e} — 다시 돌리면 이어서 셉니다.')
        return
    print(f'다 셌어요. 이번 호출 {calls:,}번.', flush=True)

    pool['qname'] = [search_name(r) for _, r in pool.iterrows()]
    pool['id'] = [f"{query_of(q, g)}@{a:.4f},{b:.4f}" for q, g, a, b in zip(pool['qname'], pool['gu'], pool['lat'], pool['lng'])]
    pool['recent90'] = pool['id'].map(lambda k: cache[k]['est90'])  # 500개를 넘으면 추정값
    pool['total'] = pool['id'].map(lambda k: cache[k]['total'])
    pool['capped'] = pool['id'].map(lambda k: cache[k]['capped'])
    pool['recent'] = pool.apply(lambda r: f"{r['recent90']:,}{' (추정)' if r['capped'] else ''}", axis=1)
    pool['star'] = np.where(pool['representative'], '★', '')
    hot = pool.sort_values(['recent90', 'total'], ascending=False)
    hot[['name', 'kind', 'gu', 'lat', 'lng', 'recent90', 'capped', 'total', 'representative', 'sources']].to_csv(
        args.out / 'hot_places.csv', index=False, encoding='utf-8-sig')

    cols = ['star', 'name', 'kind', 'gu', 'recent', 'total']
    area_kinds = {'거리·동네', '번화가'}
    # 같은 검색어로 두 번 잡힌 곳(예: 청계천)은 한 번만 보여 준다
    shown = hot.drop_duplicates('qname')
    venues = shown[~shown['kind'].isin(area_kinds)]
    areas_ = shown[shown['kind'].isin(area_kinds)]
    lines = ['# 요즘 화제인 활동 장소 (카카오 블로그 최근 90일 글 수, 자동 생성)', '',
             f'기준일 {datetime.now(KST):%Y-%m-%d}. "장소 이름 + 구"로 최신순 검색, 제목·미리보기에 이름이 든 글만 셌다. '
             f'최대 500개까지 세고, 넘으면 500개가 쌓인 기간으로 90일 글 수를 추정했다(추정, 검색 결과 전체 수를 넘지 않게). '
             f'total = 검색 결과 전체 수(이름 없는 글도 섞임). ★ = 대표 명소.', '',
             f"장소 {len(pool):,}곳. 최근 90일 글이 1개 이상 {int((pool['recent90'] > 0).sum()):,}곳, "
             f"30개 이상 {int((pool['recent90'] >= 30).sum()):,}곳, 100개 이상 {int((pool['recent90'] >= 100).sum()):,}곳.", '',
             '## 가장 화제인 장소 50곳 (동네 이름 제외)', '', md(venues.head(50)[cols]), '',
             '## 동네·번화가 (이름에 그 동네 글이 다 걸려서 장소와 따로 본다)', '', md(areas_.head(25)[cols]), '']
    bong = pool[pool['name'].str.contains('봉은사')]
    if len(bong):
        b = bong.iloc[0]
        rank = int((pool['recent90'] > b['recent90']).sum()) + 1
        lines += [f"봉은사: 최근 90일 {b['recent']}개, {len(pool):,}곳 중 {rank}위", '']
    lines += ['## 종류별 상위', '']
    for kind, d in venues.groupby('kind', sort=False):
        if len(d) >= 3:
            lines += [f'### {kind}', '', md(d.head(8)[cols]), '']
    sleeper = venues[~venues['representative'] & (venues['recent90'] >= 30)]
    lines += ['## 대표 명소가 아닌데 화제인 곳 (30개 이상, 동네 이름 제외)', '', md(sleeper.head(40)[cols]), '']
    lines += ['## 대표 명소 여부별 화제성', '',
              md(pool.groupby('representative')['recent90'].describe()[['count', '25%', '50%', '75%']].round(1)
                 .rename(index={True: '대표 명소', False: '그 밖'}).reset_index()), '']

    stations = ap.load_stations(args.raw)
    lines += ['## 역별: 걸어서 20분 안에서 화제인 곳', '']
    for name in EXAMPLES:
        s = stations[stations['name'] == name]
        if s.empty:
            continue
        s = s.iloc[0]
        d = ap.haversine_m(s['lat'], s['lng'], pool['lat'].to_numpy(), pool['lng'].to_numpy())
        near = pool.assign(dist=d.astype(int))[d <= ap.WALK_20].sort_values('recent90', ascending=False)
        lines += [f'### {name}역 (20분 안 {len(near)}곳, 글 30개 이상 {int((near["recent90"] >= 30).sum())}곳)', '',
                  md(near.head(8)[['star', 'name', 'kind', 'dist', 'recent']]), '']
    (args.out / 'hot_places.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    print('결과: results/hot_places.md, hot_places.csv')


if __name__ == '__main__':
    main()
