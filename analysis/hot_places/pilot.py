"""동네 핫플 파일럿 (시안용, 앱에는 넣지 않음).

서울 주요 장소 영역(실시간 도시데이터 121장소 shp) 안의 카페·음식점·문화시설·관광명소를 카카오 장소 검색으로 모으고,
카카오 블로그 검색(최신순)으로 '최근 4주 글 수'와 '그 전 8주(4주 환산)'를 세서 요즘 뜨는 곳을 골라 본다.

거르기(검증) 단계를 하나씩 세어 기록한다:
  - 이름이 글 제목·미리보기에 없는 글 제외 (앱과 같은 규칙)
  - 협찬·광고 표시가 보이는 글 제외 (lib/services/sponsored_posts.dart 와 같은 말)
  - 프랜차이즈 제외 (카카오 분류 끝 단계가 가게 이름에 들어 있으면 브랜드로 본다)
  - 한 블로그가 여러 번 쓴 글은 블로그 수로 따로 센다

키는 dart_defines.json(KAKAO_REST_API_KEY)에서 읽고 출력하지 않는다. 글 내용은 저장하지 않고 숫자만 저장한다.
"""

import argparse
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path

import numpy as np
import shapefile  # pyshp
from matplotlib.path import Path as MplPath

KST = timezone(timedelta(hours=9))
BLOG_URL = 'https://dapi.kakao.com/v2/search/blog'
CAT_URL = 'https://dapi.kakao.com/v2/local/search/category.json'
CATEGORIES = {'CE7': '카페', 'FD6': '음식점', 'CT1': '문화시설', 'AT4': '관광명소'}
RECENT_DAYS = 28
BASE_DAYS = 84  # 28~84일 전 = 그 전 8주
MAX_PAGES = 10
STRIP = re.compile(r'[\s·\-_,.&!?:\'"/()\[\]]')

SPONSOR_WORDS = [
    '협찬', '제공받아', '제공 받아', '제공받았', '제공 받았', '원고료', '체험단', '소정의', '업체로부터',
    '광고', '서포터즈', '지원받아', '지원 받아', '지원받았', '무상으로', '초대받아', '초청받아',
    '슈퍼멤버스', '레뷰', '리뷰노트', '강남맛집체험단', '디너의여왕', '체리뷰',
    '모두의블로그', '서울오빠', '포블로그', '놀러와체험단', '구구다스', '리뷰플레이스',
]
NOT_SPONSORED = re.compile(r'(광고|협찬|체험단)\s*(아님|아닙니다|아니에요|아니고|아닌|없음|없는|없이|[xX×❌])|내\s?돈\s?내\s?산')
NOT_PAID = re.compile(r'내\s?돈\s?내\s?산\s*(아님|아닙니다|아니에요|아니고|아닌|[xX×❌])')


class Stop(Exception):
    pass


def looks_sponsored(text: str) -> bool:
    if NOT_PAID.search(text):
        return True
    if NOT_SPONSORED.search(text):
        return False
    return any(w in text for w in SPONSOR_WORDS)


def html_plain(text: str) -> str:
    t = re.sub(r'<[^>]+>', '', text or '')
    for a, b in (('&quot;', '"'), ('&amp;', '&'), ('&lt;', '<'), ('&gt;', '>'), ('&#39;', "'")):
        t = t.replace(a, b)
    return t


def squash(text: str) -> str:
    return STRIP.sub('', text).lower()


def core_name(name: str) -> str:
    """'카페 어니언 성수' → '카페어니언성수'. 지점 표시('OO점')는 떼지 않는다 (작은 가게는 지점이 없다)."""
    base = re.sub(r'\(.*?\)|\[.*?\]', '', name).strip()
    return squash(base)


def blog_id(doc) -> str:
    url = str(doc.get('url') or '')
    m = re.match(r'https?://(?:m\.)?blog\.naver\.com/([^/?#]+)', url)
    if m:
        return 'naver:' + m.group(1).lower()
    m = re.match(r'https?://([^./]+)\.tistory\.com', url)
    if m:
        return 'tistory:' + m.group(1).lower()
    return 'name:' + str(doc.get('blogname') or url)


def get(key: str, url: str, params: dict):
    q = urllib.parse.urlencode(params)
    req = urllib.request.Request(f'{url}?{q}', headers={'Authorization': f'KakaoAK {key}'})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.loads(r.read().decode('utf-8'))
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                raise Stop(f'카카오 키 거절 (HTTP {e.code})')
            if e.code == 429:
                time.sleep(8 * (attempt + 1))
                continue
            if attempt == 3:
                raise Stop(f'카카오 요청 실패 (HTTP {e.code})')
        except Exception as e:  # 네트워크
            if attempt == 3:
                raise Stop(f'카카오 요청 실패 ({type(e).__name__})')
        time.sleep(1 + attempt)
    raise Stop('카카오 요청이 계속 막힘 (429)')


def load_area(raw: Path, name: str):
    shp = next((raw / 'seoul_121' / 'areas').glob('*.shp'))
    cpg = shp.with_suffix('.cpg')
    enc = cpg.read_text(encoding='ascii').strip() if cpg.exists() else 'cp949'
    reader = shapefile.Reader(str(shp), encoding=enc)
    fields = [f[0] for f in reader.fields[1:]]
    for sr in reader.shapeRecords():
        rec = dict(zip(fields, sr.record))
        nm = next((str(v) for k, v in rec.items() if 'NM' in k.upper() or '명' in k), '')
        if nm == name:
            pts = np.array(sr.shape.points)  # (경도, 위도)
            parts = list(sr.shape.parts) + [len(pts)]
            polys = [MplPath(pts[parts[i]:parts[i + 1]]) for i in range(len(parts) - 1)]
            return pts, polys
    raise SystemExit(f'영역을 못 찾음: {name}')


def inside(polys, lng: float, lat: float) -> bool:
    return any(p.contains_point((lng, lat)) for p in polys)


def collect_places(key: str, pts, polys, calls: list):
    """영역을 감싸는 사각형을 카카오 분류 검색으로 훑는다. 한 사각형에 45곳이 넘으면 4칸으로 나눈다."""
    found = {}
    x1, y1 = pts[:, 0].min(), pts[:, 1].min()
    x2, y2 = pts[:, 0].max(), pts[:, 1].max()

    def scan(code, a, b, c, d, depth):
        rect = f'{a:.6f},{b:.6f},{c:.6f},{d:.6f}'
        first = get(key, CAT_URL, {'category_group_code': code, 'rect': rect, 'page': 1, 'size': 15})
        calls.append(1)
        total = int(first.get('meta', {}).get('total_count') or 0)
        if total > 45 and depth < 7:
            mx, my = (a + c) / 2, (b + d) / 2
            for r in ((a, b, mx, my), (mx, b, c, my), (a, my, mx, d), (mx, my, c, d)):
                scan(code, *r, depth + 1)
            return
        docs = list(first.get('documents') or [])
        page = 1
        meta = first.get('meta', {})
        while not meta.get('is_end') and page < 3:
            page += 1
            data = get(key, CAT_URL, {'category_group_code': code, 'rect': rect, 'page': page, 'size': 15})
            calls.append(1)
            docs += data.get('documents') or []
            meta = data.get('meta', {})
        for d in docs:
            lng, lat = float(d['x']), float(d['y'])
            if inside(polys, lng, lat):
                found[d['id']] = {
                    'id': d['id'], 'name': d['place_name'], 'category': d.get('category_name', ''),
                    'group': CATEGORIES.get(code, code), 'address': d.get('address_name', ''),
                    'lat': lat, 'lng': lng, 'url': d.get('place_url', ''),
                }

    for code in CATEGORIES:
        scan(code, x1, y1, x2, y2, 0)
    return list(found.values())


def brand_of(place) -> str | None:
    """카카오 분류 끝 단계가 가게 이름에 들어 있으면 브랜드(프랜차이즈)로 본다.
    예: '음식점 > 카페 > 커피전문점 > 스타벅스' + '스타벅스 성수역점'"""
    parts = [p.strip() for p in place['category'].split('>')]
    if len(parts) < 3:
        return None
    last = parts[-1]
    generic = {'카페', '커피전문점', '디저트카페', '베이커리', '제과,베이커리', '한식', '양식', '일식', '중식', '술집',
               '실내포차', '이자카야', '와인바', '호프,요리주점', '분식', '고기', '육류,고기', '삼겹살', '테마카페',
               '갤러리카페', '북카페', '애견카페', '퓨전요리', '아시아음식', '태국음식', '베트남음식', '이탈리안',
               '햄버거', '피자', '치킨', '도넛', '샌드위치', '샐러드', '브런치', '패스트푸드'}
    if last in generic or len(parts) < 4:
        return None
    return last if squash(last) and squash(last) in squash(place['name']) else None


def count_posts(key: str, place, gu: str, now: datetime, calls: list):
    core = core_name(place['name'])
    query = f"{re.sub(r'\(.*?\)', '', place['name']).strip()} {gu}"
    since_recent = now - timedelta(days=RECENT_DAYS)
    since_base = now - timedelta(days=BASE_DAYS)
    st = {'seen': 0, 'no_name': 0, 'sponsored': 0, 'recent': 0, 'prior': 0, 'blogs_recent': set(),
          'oldest_match': None, 'capped': False, 'ended': False}
    for page in range(1, MAX_PAGES + 1):
        data = get(key, BLOG_URL, {'query': query, 'sort': 'recency', 'size': 50, 'page': page})
        calls.append(1)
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
            st['seen'] += 1
            text = html_plain(f"{d.get('title', '')} {d.get('contents', '')}")
            if not core or core not in squash(text):
                st['no_name'] += 1
                continue
            if looks_sponsored(text):
                st['sponsored'] += 1
                continue
            if st['oldest_match'] is None or dt < st['oldest_match']:
                st['oldest_match'] = dt
            if dt >= since_recent:
                st['recent'] += 1
                st['blogs_recent'].add(blog_id(d))
            else:
                st['prior'] += 1
        meta = data.get('meta', {})
        if not docs or meta.get('is_end'):
            st['ended'] = True
            break
        if oldest is not None and oldest < since_base:
            break
        if page == MAX_PAGES:
            st['capped'] = True
        time.sleep(0.03)
    st['blogs_recent'] = len(st['blogs_recent'])
    st['oldest_match'] = st['oldest_match'].isoformat() if st['oldest_match'] else None
    return st


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--repo', type=Path, required=True)
    ap.add_argument('--raw', type=Path, required=True)
    ap.add_argument('--out', type=Path, required=True)
    ap.add_argument('--areas', nargs='+', default=['성수카페거리', '연남동'])
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')

    key = str(json.loads((args.repo / 'dart_defines.json').read_text(encoding='utf-8')).get('KAKAO_REST_API_KEY', '')).strip()
    if not key:
        raise SystemExit('KAKAO_REST_API_KEY 없음')
    now = datetime.now(KST)
    args.out.mkdir(parents=True, exist_ok=True)
    report = {'date': now.isoformat(), 'areas': {}}

    for area in args.areas:
        calls_local, calls_blog = [], []
        pts, polys = load_area(args.raw, area)
        places = collect_places(key, pts, polys, calls_local)
        print(f'[{area}] 영역 안 장소 {len(places)}곳 (카카오 장소 검색 {len(calls_local)}번)')

        def work(p):
            parts = p['address'].split()
            gu = parts[1] if len(parts) > 1 else '서울'
            try:
                return p, count_posts(key, p, gu, now, calls_blog)
            except Stop as e:
                return p, {'error': str(e)}

        with ThreadPoolExecutor(max_workers=5) as pool:
            results = list(pool.map(work, places))

        rows = []
        for p, st in results:
            row = dict(p)
            row.update(st)
            row['brand'] = brand_of(p)
            row['short_name'] = len(core_name(p['name'])) <= 2
            rows.append(row)
        print(f'[{area}] 블로그 검색 {len(calls_blog)}번')
        report['areas'][area] = {'places': rows, 'local_calls': len(calls_local), 'blog_calls': len(calls_blog)}

    (args.out / 'pilot.json').write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding='utf-8')
    print('저장:', args.out / 'pilot.json')


if __name__ == '__main__':
    main()
