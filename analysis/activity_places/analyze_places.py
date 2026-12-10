"""대표 활동 장소를 공공데이터로 모아, 서울 지하철역마다 걸어서 갈 수 있는 곳이 몇 곳인지 센다.

입력 (--raw, 저장소 밖):
  museums/museums.csv          전국박물관미술관정보표준데이터 (EUC-KR)
  parks/parks.csv              전국도시공원정보표준데이터 (EUC-KR)
  seoul_121/areas/*.shp        서울시 주요 121장소 영역 (WGS84), seoul_121/places.xlsx
  seoul_api/*.json             문화공간 정보, 대규모점포 인허가(EPSG:5174), 지하철 역사 위치  ← collect.py
  tourapi/tour_*.json          관광공사 서울 관광지(12)·문화시설(14)·레포츠(28)·쇼핑(38)   ← collect.py
  --travel: AI Hub 여행로그 폴더 (있으면 여행자가 많이 간 곳을 더한다)

거리는 앱과 같은 규칙: 도보 N분 = 직선 N×67/1.3 m (20분 ≈ 1,031m, 10분 ≈ 515m).
결과: results/activity_pool.md, station_coverage.csv, station_coverage.png, pool_summary.json

    analysis/.venv/Scripts/python -I analysis/activity_places/analyze_places.py --raw "C:/Course Project/activity_data/raw" --travel "C:/Course Project/aihub_travel_log"
"""

import argparse
import glob
import json
import math
import re
import sys
from pathlib import Path

import matplotlib

matplotlib.use('Agg')
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.path import Path as MplPath  # noqa: E402
import numpy as np  # noqa: E402
import pandas as pd  # noqa: E402
import shapefile  # noqa: E402  (pyshp)
from pyproj import Transformer  # noqa: E402

WALK_M_PER_MIN = 67
WALK_10 = round(10 * WALK_M_PER_MIN / 1.3)
WALK_20 = round(20 * WALK_M_PER_MIN / 1.3)
SEOUL_BOX = (37.41, 37.72, 126.76, 127.19)  # 위도, 위도, 경도, 경도 (대략)

ATTRIBUTION = [
    '서울특별시 공공데이터(문화공간 정보, 대규모점포 인허가 정보, 역사마스터 정보, 실시간 도시데이터 주요 121장소) — 공공누리 1유형',
    '한국관광공사 TourAPI(국문 관광정보 서비스) — 공공누리',
    '공공데이터포털 전국박물관미술관정보표준데이터·전국도시공원정보표준데이터',
    '과학기술정보통신부·한국지능정보사회진흥원 AI Hub 「국내 여행로그 데이터(수도권) (2023)」(여행자가 많이 간 곳)',
]

# 서울 문화공간 분류 → 종류 (도서관·문화원은 뺀다)
CULTURE_SUBJ = {'미술관/갤러리': '전시·미술관', '공연장': '공연장', '박물관/기념관': '박물관·기념관',
                '문화예술회관': '공연장', '기타': '복합문화공간'}
CULTURE_SKIP = re.compile(r'도서관|문화원|주민|구민|복지|교육|연습|학원')
# 관광공사 분류 코드(lclsSystm3) → 종류. 서울 자료의 코드별 이름을 보고 정했다 (2026-11-18). 여기 없는 코드는 뺀다
# (사찰·성당, 동상·기념비·묘역, 도서관·문화원, 청소년센터·운동장·수영장, 개별 매장 SH040300 등)
TOUR_CODE_KIND = {
    'VE030100': '공원·자연', 'VE030500': '공원·자연', 'VE030400': '공원·자연', 'NA040500': '공원·자연',
    'NA010100': '공원·자연', 'LS011900': '공원·자연', 'LS010200': '공원·자연',
    'EX070200': '거리·동네', 'VE040100': '거리·동네',
    'HS011200': '고궁·역사', 'EX061000': '복합문화공간',
    'VE070600': '전시·미술관', 'VE070300': '전시·미술관', 'VE060100': '공연장', 'VE090400': '공연장',
    'VE070100': '박물관·기념관', 'VE070200': '박물관·기념관', 'VE070500': '박물관·기념관',
    'VE070400': '복합문화공간', 'VE120100': '서점', 'VE020400': '전망·테마',
    'AC050100': '레포츠·체험', 'LS010900': '레포츠·체험', 'LS011300': '레포츠·체험', 'LS011200': '레포츠·체험',
    'LS020100': '레포츠·체험', 'LS020300': '레포츠·체험', 'LS011000': '레포츠·체험', 'LS020200': '레포츠·체험',
    'SH010100': '쇼핑몰·거리', 'SH020100': '쇼핑몰·거리', 'SH020200': '쇼핑몰·거리', 'SH050200': '쇼핑몰·거리',
    'SH070100': '쇼핑몰·거리', 'SH050100': '공방·체험', 'SH060200': '시장', 'SH060100': '시장',
}
PARK_KINDS = {'근린공원', '문화공원', '역사공원', '수변공원', '체육공원', '생태공원', '도시자연공원', '도시농업공원', '주제공원', '방재공원'}
PARK_MIN_AREA = 50_000  # m², 큰 공원만
STORE_KINDS = {'백화점', '복합쇼핑몰', '쇼핑센터'}
STORE_NAME = re.compile(r'몰|백화점|스퀘어|아울렛|타워|플라자|쇼핑|현대|롯데|신세계|갤러리아|스타필드|IFC|코엑스', re.I)
STORE_NOT = re.compile(r'마트|홈플러스|코스트코|트레이더스|하나로|농협|슈퍼|가구|전자|건자재|자동차|공구|청과|농수산')


def to_float(v):
    try:
        f = float(str(v).strip())
        return f if math.isfinite(f) else None
    except (TypeError, ValueError):
        return None


def in_seoul(lat, lng):
    return lat is not None and lng is not None and SEOUL_BOX[0] <= lat <= SEOUL_BOX[1] and SEOUL_BOX[2] <= lng <= SEOUL_BOX[3]


def norm_name(name: str) -> str:
    s = re.sub(r'\(.*?\)|\[.*?\]', '', str(name))
    s = re.sub(r'서울특별시|서울시립|서울|국립|시립|구립|\s|·|-|_|,|\.', '', s)
    return s.lower()


def haversine_m(lat1, lng1, lat2, lng2):
    lat1, lng1, lat2, lng2 = map(np.radians, (lat1, lng1, lat2, lng2))
    a = np.sin((lat2 - lat1) / 2) ** 2 + np.cos(lat1) * np.cos(lat2) * np.sin((lng2 - lng1) / 2) ** 2
    return 6_371_000 * 2 * np.arcsin(np.sqrt(a))


def place(name, kind, lat, lng, source, **extra):
    return {'name': str(name).strip(), 'kind': kind, 'lat': lat, 'lng': lng, 'source': source, **extra}


def gu_of(addr) -> str | None:
    """'서울특별시 강남구 봉은사로 531' → '강남구'"""
    parts = str(addr or '').split()
    return parts[1] if len(parts) > 1 and parts[1].endswith('구') else None


# --extra: 화제성(블로그 글 수)으로 거를 수 있으니 처음엔 뺐던 것도 넣는다
EXTRA_TOUR_KIND = {'HS030100': '사찰·성당', 'HS030200': '사찰·성당'}
FLAGSHIP = re.compile(r'플래그십|플래그쉽|팝업|flagship|pop-?up', re.I)
HUB_SKIP = {'시의회 앞'}


def load_json(path: Path):
    return json.loads(path.read_text(encoding='utf-8')) if path.exists() else []


def culture_kind(subj: str, name: str) -> str:
    text = f'{subj} {name}'
    if re.search(r'공연|극장|아트홀|씨어터|홀$', text):
        return '공연장'
    if re.search(r'미술|갤러리|아트', text):
        return '전시·미술관'
    if re.search(r'박물|기념관|역사관|전시', text):
        return '박물관·기념관'
    return '복합문화공간'


THEME = re.compile(r'아쿠아리움|롯데월드$|랜드$|동물원|전망대|서울스카이|N서울타워|남산서울타워|천문대')
PALACE = re.compile(r'^(경복|창덕|창경|덕수|경희)궁$|^종묘$')


def name_kind(title: str):
    """이름만 보고 확실한 종류 (다른 규칙보다 먼저)"""
    if THEME.search(title):
        return '전망·테마'
    if PALACE.search(title.strip()):
        return '고궁·역사'
    return None


# 여행로그 방문지 유형 → 종류
TRAVEL_KIND = {'4': '쇼핑몰·거리', '10': '쇼핑몰·거리', '2': '고궁·역사', '1': '공원·자연', '7': '공원·자연',
               '13': '레포츠·체험', '6': '전망·테마', '5': '레포츠·체험', '8': '축제·행사', '12': '관광지'}
# 121장소 분류 → 종류 (인구밀집지역은 역·공항·터미널이라 활동 장소에서 뺀다)
AREA_KIND = {'공원': '공원·자연', '고궁·문화유산': '고궁·역사', '발달상권': '거리·동네', '관광특구': '거리·동네'}


def collect_places(raw: Path, travel: Path | None, extra: bool = False):
    rows = []

    # 1. 서울 문화공간 정보 (X_COORD=위도, Y_COORD=경도로 이름이 뒤바뀌어 있다)
    for r in load_json(raw / 'seoul_api' / 'cultural_spaces.json'):
        name, subj = r.get('FAC_NAME', ''), r.get('SUBJCODE', '')
        if subj not in CULTURE_SUBJ or CULTURE_SKIP.search(name):
            continue
        lat, lng = to_float(r.get('X_COORD')), to_float(r.get('Y_COORD'))
        if lat and lng and lat > lng:  # 위도·경도가 제자리에 들어온 행
            lat, lng = lng, lat
        if in_seoul(lat, lng):
            rows.append(place(name, name_kind(name) or CULTURE_SUBJ[subj], lat, lng, '서울 문화공간', subj=subj,
                              closed=r.get('CLOSEDAY', ''), fee=r.get('ENTR_FEE', ''), gu=r.get('GNGU') or None))

    # 2. 서울 대규모점포 (영업 중인 백화점·복합쇼핑몰·쇼핑센터만). 좌표 EPSG:5174
    to_wgs = Transformer.from_crs('EPSG:5174', 'EPSG:4326', always_xy=True)
    for r in load_json(raw / 'seoul_api' / 'large_stores.json'):
        name, kind = str(r.get('BPLCNM', '')), str(r.get('UPTAENM', '')).strip()
        if not str(r.get('TRDSTATENM', '')).startswith('영업') or STORE_NOT.search(name):
            continue
        # 백화점·복합쇼핑몰·쇼핑센터, 또는 분류가 비었어도 이름이 쇼핑몰인 곳
        if kind not in STORE_KINDS and not (kind in {'그 밖의 대규모점포', '구분없음', ''} and STORE_NAME.search(name)):
            continue
        x, y = to_float(r.get('X')), to_float(r.get('Y'))
        if x is None or y is None:
            continue
        lng, lat = to_wgs.transform(x, y)
        if in_seoul(lat, lng):
            rows.append(place(r.get('BPLCNM', ''), '쇼핑몰·거리', lat, lng, '서울 대규모점포', subj=r.get('UPTAENM'),
                              gu=gu_of(r.get('SITEWHLADDR') or r.get('RDNWHLADDR'))))

    # 3. 박물관·미술관 표준데이터 (서울)
    museums = raw / 'museums' / 'museums.csv'
    if museums.exists():
        df = pd.read_csv(museums, encoding='cp949', dtype=str)
        for _, r in df.iterrows():
            addr = str(r.get('소재지도로명주소') or r.get('소재지지번주소') or '')
            lat, lng = to_float(r.get('위도')), to_float(r.get('경도'))
            if addr.startswith('서울') and in_seoul(lat, lng):
                kind = name_kind(r['시설명']) or ('전시·미술관' if '미술' in str(r.get('박물관미술관구분', '')) else '박물관·기념관')
                rows.append(place(r['시설명'], kind, lat, lng, '박물관미술관 표준', closed=r.get('휴관정보', ''), gu=gu_of(addr)))

    # 4. 도시공원 표준데이터 (서울, 큰 공원)
    parks = raw / 'parks' / 'parks.csv'
    if parks.exists():
        df = pd.read_csv(parks, encoding='cp949', dtype=str)
        for _, r in df.iterrows():
            addr = str(r.get('소재지도로명주소') or r.get('소재지지번주소') or '')
            area = to_float(r.get('공원면적')) or 0
            lat, lng = to_float(r.get('위도')), to_float(r.get('경도'))
            if addr.startswith('서울') and r.get('공원구분') in PARK_KINDS and area >= PARK_MIN_AREA and in_seoul(lat, lng):
                rows.append(place(r['공원명'], '공원·자연', lat, lng, '도시공원 표준', area=area, gu=gu_of(addr)))

    # 5. 관광공사 TourAPI (서울)
    for path in sorted((raw / 'tourapi').glob('tour_*.json')):
        for it in load_json(path):
            title = str(it.get('title', ''))
            code = str(it.get('lclsSystm3', ''))
            kind = TOUR_CODE_KIND.get(code)
            if not kind and extra:
                kind = EXTRA_TOUR_KIND.get(code) or ('쇼핑몰·거리' if code == 'SH040300' and FLAGSHIP.search(title) else None)
            if not kind:
                continue
            lat, lng = to_float(it.get('mapy')), to_float(it.get('mapx'))
            if in_seoul(lat, lng):
                rows.append(place(title, name_kind(title) or kind, lat, lng, '관광공사', image=bool(it.get('firstimage')),
                                  gu=gu_of(it.get('addr1'))))

    # 6. 서울 주요 121장소 (영역 → 가운데 점)
    shp = glob.glob(str(raw / 'seoul_121' / 'areas' / '*.shp'))
    areas = []
    if shp:
        cpg = Path(shp[0]).with_suffix('.cpg')
        encoding = cpg.read_text(encoding='ascii').strip() if cpg.exists() else 'cp949'  # 이 파일은 UTF-8
        reader = shapefile.Reader(shp[0], encoding=encoding)
        fields = [f[0] for f in reader.fields[1:]]
        for sr in reader.shapeRecords():
            rec = dict(zip(fields, sr.record))
            pts = np.array(sr.shape.points)
            if not len(pts):
                continue
            lng, lat = pts[:, 0].mean(), pts[:, 1].mean()
            name = next((str(v) for k, v in rec.items() if 'NM' in k.upper() or '명' in k), str(list(rec.values())[0]))
            category = next((str(v) for k, v in rec.items() if 'CATE' in k.upper() or '분류' in k), '')
            kind = AREA_KIND.get(category)
            if extra and category == '인구밀집지역' and name not in HUB_SKIP:
                kind = '고궁·역사' if name == '숭례문' else '번화가'
            parts = list(sr.shape.parts) + [len(pts)]
            polys = [MplPath(pts[parts[i]:parts[i + 1]]) for i in range(len(parts) - 1)]
            areas.append({'name': name, 'category': category, 'kind': kind, 'lat': lat, 'lng': lng,
                          'points': pts, 'polys': polys})
            if kind:
                rows.append(place(name, kind, lat, lng, '서울 121장소', area_category=category))

    # 7. 여행로그: 서울에서 여행자 3명 이상이 간 활동 장소
    if travel and travel.exists():
        rows += travel_places(travel)

    return pd.DataFrame(rows), areas


def travel_places(travel: Path):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'travel_log'))  # 우리 코드
    import analyze as base  # noqa: E402

    t = {k: base.load(travel, k) for k in base.TABLES}
    p = base.places_of(base.build_visits(t))
    a = p[p['seoul'] & (p['slot'] == '활동')].copy()
    a['name'] = a['POI_NM'].where(a['POI_NM'].fillna('').str.strip() != '', a['VISIT_AREA_NM']).fillna('').str.strip()
    a['key'] = a['name'].map(norm_name)
    g = a.dropna(subset=['x', 'y']).groupby('key')
    out = []
    for key, d in g:
        travelers = d['TRAVEL_ID'].nunique()
        if not key or travelers < 5:  # 장소 이름은 서로 다른 여행자 5명 이상일 때만 쓴다 (travel_log 분석과 같은 기준)
            continue
        name = d['name'].mode().iat[0]
        vtype = d['type'].mode().iat[0]
        kind = name_kind(name) or (culture_kind('', name) if vtype == '3' else TRAVEL_KIND.get(vtype, '관광지'))
        addr = d['ROAD_NM_ADDR'].fillna(d['LOTNO_ADDR']).dropna()
        out.append(place(name, kind, float(d['y'].median()), float(d['x'].median()),
                         '여행로그', travelers=int(travelers), satisfaction=round(float(d['dgs'].mean()), 2),
                         gu=gu_of(addr.mode().iat[0]) if len(addr) else None))
    return out


def merge_places(df: pd.DataFrame) -> pd.DataFrame:
    """이름이 비슷하고 300m 안이면 같은 곳. 출처를 모아 대표성을 센다."""
    df = df.dropna(subset=['lat', 'lng']).reset_index(drop=True)
    df['key'] = df['name'].map(norm_name)
    df = df[df['key'].str.len() >= 2].reset_index(drop=True)
    parent = list(range(len(df)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    lat, lng, keys = df['lat'].to_numpy(), df['lng'].to_numpy(), df['key'].tolist()
    cell = {}
    for i in range(len(df)):
        cell.setdefault((round(lat[i], 2), round(lng[i], 2)), []).append(i)
    for i in range(len(df)):
        ci = (round(lat[i], 2), round(lng[i], 2))
        for dl in (-0.01, 0, 0.01):
            for dg in (-0.01, 0, 0.01):
                for j in cell.get((round(ci[0] + dl, 2), round(ci[1] + dg, 2)), []):
                    if j <= i:
                        continue
                    a, b = keys[i], keys[j]
                    short, long_ = sorted((a, b), key=len)
                    d = haversine_m(lat[i], lng[i], lat[j], lng[j])
                    # 같은 이름이면 500m, 한쪽 이름이 다른 쪽에 들어 있으면 길이가 비슷하고 300m 안일 때만
                    # ('롯데월드'와 '롯데월드민속박물관'은 다른 곳)
                    if (a == b and d <= 500) or (short in long_ and len(short) / len(long_) >= 0.6 and d <= 300):
                        parent[find(j)] = find(i)
    df['group'] = [find(i) for i in range(len(df))]

    merged = []
    for _, d in df.groupby('group'):
        # 여행로그에만 있고 이름이 'OO점'이면 장소 이름이 잘못 붙은 기록일 때가 많아 뺀다
        # (예: 명동에 찍힌 '2001아울렛 구로점', 롯데월드몰 안 매장 이름)
        if set(d['source']) == {'여행로그'} and d['name'].str.strip().str.endswith('점').all():
            continue
        # 종류: 이름 규칙 → 121장소 분류 → 기관 목록 → 여행로그 순으로 믿는다
        named = [name_kind(n) for n in d['name'] if name_kind(n)]
        area_kinds = list(d.loc[d['source'] == '서울 121장소', 'kind'])
        listed = list(d.loc[~d['source'].isin(['여행로그', '서울 121장소']), 'kind'])
        kinds = named or area_kinds or listed or list(d['kind'])
        travelers = d['travelers'].max() if 'travelers' in d and d['travelers'].notna().any() else 0
        gus = d['gu'].dropna() if 'gu' in d else pd.Series(dtype=str)
        merged.append({
            'name': d.loc[d['name'].str.len().idxmin(), 'name'],
            'names': ' | '.join(sorted(set(d['name']))),
            'gu': gus.mode().iat[0] if len(gus) else None,
            'kind': pd.Series(kinds).mode().iat[0],
            'lat': d['lat'].mean(), 'lng': d['lng'].mean(),
            'sources': ' · '.join(sorted(set(d['source']))),
            'n_sources': d['source'].nunique(),
            'in_121': int((d['source'] == '서울 121장소').any()),
            'travelers': int(travelers or 0),
            'satisfaction': d['satisfaction'].max() if 'satisfaction' in d and d['satisfaction'].notna().any() else None,
        })
    m = pd.DataFrame(merged)
    # 주요 121장소(역·공항 제외) 영역 안에 있는지
    pts = m[['lng', 'lat']].to_numpy()
    inside = np.zeros(len(m), dtype=bool)
    for a in areas_for_merge:
        if a['kind']:
            for poly in a['polys']:
                inside |= poly.contains_points(pts)
    m['in_area'] = inside.astype(int)
    # 대표 점수: 여러 기관 목록에 같이 나올수록, 주요 121장소이거나 그 안일수록, 여행자가 많이 갈수록
    m['score'] = (m['n_sources'] + m['in_121'] + 0.5 * m['in_area'] + np.log1p(m['travelers'])).round(2)
    # 대표 명소: 주요 121장소이거나, 여행자 5명 이상이 갔거나, 서로 다른 목록 3곳 이상에 나오는 곳
    # (갤러리·공연장은 문화공간과 관광공사 두 목록에 같이 실리는 경우가 많아 2곳으로는 대표라고 보기 어렵다)
    m['representative'] = (m['in_121'] == 1) | (m['travelers'] >= 5) | (m['n_sources'] >= 3)
    return m.sort_values('score', ascending=False).reset_index(drop=True)


areas_for_merge = []  # main()에서 채운다


def load_stations(raw: Path) -> pd.DataFrame:
    rows = load_json(raw / 'seoul_api' / 'subway_stations.json')
    df = pd.DataFrame(rows)
    if df.empty:
        return df
    df['lat'] = pd.to_numeric(df['LAT'], errors='coerce')
    df['lng'] = pd.to_numeric(df['LOT'], errors='coerce')
    df['name'] = df['BLDN_NM'].str.replace(r'\(.*?\)', '', regex=True).str.strip()
    df = df.dropna(subset=['lat', 'lng'])
    df = df[[in_seoul(a, b) for a, b in zip(df['lat'], df['lng'])]]
    st = df.groupby('name').agg(lat=('lat', 'mean'), lng=('lng', 'mean'),
                                lines=('ROUTE', lambda s: ', '.join(sorted(set(s))))).reset_index()
    # 서울 역만: 가장 가까운 공원(전국 도시공원 표준데이터, 주소에 시도가 있다)이 서울이면 서울 역으로 본다
    parks = raw / 'parks' / 'parks.csv'
    if parks.exists():
        p = pd.read_csv(parks, encoding='cp949', dtype=str)
        p['lat'] = pd.to_numeric(p['위도'], errors='coerce')
        p['lng'] = pd.to_numeric(p['경도'], errors='coerce')
        p['sido'] = p['소재지도로명주소'].fillna(p['소재지지번주소']).fillna('').str.split().str[0]
        p = p.dropna(subset=['lat', 'lng'])
        p = p[(p['lat'].between(37.2, 37.9)) & (p['lng'].between(126.5, 127.4))]
        plat, plng, sido = p['lat'].to_numpy(), p['lng'].to_numpy(), p['sido'].to_numpy()
        st['sido'] = [sido[np.argmin(haversine_m(a, b, plat, plng))] for a, b in zip(st['lat'], st['lng'])]
        st = st[st['sido'].str.startswith('서울')].drop(columns='sido')
    return st.reset_index(drop=True)


def coverage(stations: pd.DataFrame, pool: pd.DataFrame) -> pd.DataFrame:
    rep = pool[pool['representative']]
    out = []
    for _, s in stations.iterrows():
        d_all = haversine_m(s['lat'], s['lng'], pool['lat'].to_numpy(), pool['lng'].to_numpy())
        d_rep = haversine_m(s['lat'], s['lng'], rep['lat'].to_numpy(), rep['lng'].to_numpy())
        # 예시 후보: 걸어서 20분 안, 대표 명소 먼저, 그다음 점수·거리 순
        near = (pool.assign(dist=d_all)[d_all <= WALK_20]
                .sort_values(['representative', 'score', 'dist'], ascending=[False, False, True]))
        out.append({
            'station': s['name'], 'lines': s['lines'], 'lat': s['lat'], 'lng': s['lng'],
            'all_10': int((d_all <= WALK_10).sum()), 'all_20': int((d_all <= WALK_20).sum()),
            'rep_10': int((d_rep <= WALK_10).sum()), 'rep_20': int((d_rep <= WALK_20).sum()),
            'top': ' / '.join(f"{'★' if r['representative'] else ''}{r['name']}({r['kind']}, {int(r['dist'])}m)"
                              for _, r in near.head(6).iterrows()),
        })
    return pd.DataFrame(out)


def md(df: pd.DataFrame) -> str:
    cols = [str(c) for c in df.columns]
    lines = ['| ' + ' | '.join(cols) + ' |', '|' + '---|' * len(cols)]
    for _, row in df.iterrows():
        lines.append('| ' + ' | '.join('' if pd.isna(x) else str(x) for x in row.tolist()) + ' |')
    return '\n'.join(lines)


def draw_map(out: Path, cov: pd.DataFrame, pool: pd.DataFrame, areas):
    plt.rcParams['font.family'] = 'Malgun Gothic'
    plt.rcParams['axes.unicode_minus'] = False
    fig, ax = plt.subplots(figsize=(9, 7.5))
    for a in areas:
        if a['kind']:
            for poly in a['polys']:
                ax.fill(poly.vertices[:, 0], poly.vertices[:, 1], color='#F2B134', alpha=.18, lw=0)
    rep = pool[pool['representative']]
    ax.scatter(rep['lng'], rep['lat'], s=4, color='#888', alpha=.5, label='대표 명소')
    bins = [-1, 0, 2, 5, 10, 10_000]
    labels = ['0곳', '1~2곳', '3~5곳', '6~10곳', '11곳 이상']
    colors = ['#C62828', '#EF8A62', '#FDDBC7', '#67A9CF', '#2166AC']
    cov = cov.assign(bucket=pd.cut(cov['rep_20'], bins, labels=labels))
    for label, color in zip(labels, colors):
        d = cov[cov['bucket'] == label]
        ax.scatter(d['lng'], d['lat'], s=26, color=color, edgecolor='#333', lw=.4, label=f'역: {label} ({len(d)})', zorder=3)
    ax.set_aspect(1 / math.cos(math.radians(37.55)))
    ax.set_title('서울 지하철역에서 걸어서 20분 안 대표 명소 수\n(노란 영역: 서울 주요 121장소 중 공원·고궁·상권·관광특구)')
    ax.legend(loc='lower left', fontsize=8, framealpha=.9)
    ax.set_xticks([])
    ax.set_yticks([])
    fig.tight_layout()
    fig.savefig(out / 'station_coverage.png', dpi=150)
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--raw', required=True, type=Path)
    parser.add_argument('--travel', type=Path)
    parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parent / 'results')
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')
    args.out.mkdir(parents=True, exist_ok=True)

    raw_places, areas = collect_places(args.raw, args.travel)
    areas_for_merge.extend(areas)
    pool = merge_places(raw_places)
    stations = load_stations(args.raw)
    cov = coverage(stations, pool) if len(stations) else pd.DataFrame()

    by_source = raw_places['source'].value_counts().rename_axis('출처').reset_index(name='장소 수(거른 뒤)')
    by_kind = (pool.groupby('kind').agg(전체=('name', 'size'), 대표=('representative', 'sum'))
               .sort_values('전체', ascending=False).reset_index())
    summary = {
        'raw_rows': int(len(raw_places)), 'merged_places': int(len(pool)),
        'representative': int(pool['representative'].sum()), 'stations': int(len(stations)),
        'walk_10_m': WALK_10, 'walk_20_m': WALK_20,
    }
    lines = ['# 대표 활동 장소와 지하철역 (자동 생성)', '', '데이터 출처:', *[f'- {a}' for a in ATTRIBUTION], '',
             f'걸어서 10분 = 직선 {WALK_10}m, 20분 = 직선 {WALK_20}m (앱과 같은 규칙).', '',
             '## 모은 장소', '', md(by_source), '',
             f"합친 뒤 {len(pool):,}곳(공공 목록 장소), 그중 대표 명소 {int(pool['representative'].sum()):,}곳 "
             '(주요 121장소이거나, 여행자 5명 이상이 갔거나, 서로 다른 목록 3곳 이상에 나오는 곳)', '',
             '## 종류별', '', md(by_kind), '',
             '## 대표 점수 상위 40곳', '',
             md(pool.head(40)[['name', 'kind', 'n_sources', 'in_121', 'in_area', 'travelers', 'score', 'sources']]), '']
    if len(cov):
        n = len(cov)
        share = {k: f"{(cov['rep_20'] >= k).mean():.0%}" for k in (1, 3, 5)}
        share_all = {k: f"{(cov['all_20'] >= k).mean():.0%}" for k in (1, 3, 5)}
        summary.update({'stations_with_famous_20': share, 'stations_with_listed_20': share_all,
                        'median_famous_20': float(cov['rep_20'].median()), 'median_listed_20': float(cov['all_20'].median()),
                        'stations_without_famous_20': int((cov['rep_20'] == 0).sum()),
                        'stations_without_any_20': int((cov['all_20'] == 0).sum())})
        lines += ['## 지하철역에서 걸어서 20분 안', '',
                  f"서울 안 역 {n}곳.", '',
                  f"- 대표 명소: 1곳 이상 {share[1]}, 3곳 이상 {share[3]}, 5곳 이상 {share[5]} (역마다 중앙값 {cov['rep_20'].median():.0f}곳)",
                  f"- 공공 목록 장소(전부): 1곳 이상 {share_all[1]}, 3곳 이상 {share_all[3]}, 5곳 이상 {share_all[5]} (중앙값 {cov['all_20'].median():.0f}곳)", '',
                  '열 이름: rep = 대표 명소 수, all = 공공 목록 장소 수, 10/20 = 걸어서 10분/20분. 후보의 ★는 대표 명소.', '',
                  '### 대표 명소가 많은 역', '', md(cov.sort_values('rep_20', ascending=False).head(15)[['station', 'lines', 'rep_10', 'rep_20', 'all_20', 'top']]), '',
                  '### 대표 명소가 하나도 없는 역', '',
                  ', '.join(cov[cov['rep_20'] == 0].sort_values('station')['station']) or '(없음)', '',
                  '### 공공 목록 장소도 하나도 없는 역', '',
                  ', '.join(cov[cov['all_20'] == 0].sort_values('station')['station']) or '(없음)', '']
        examples = ['경복궁', '성수', '홍대입구', '강남', '잠실', '여의도', '신림', '노원', '수유', '천호']
        ex = cov[cov['station'].isin(examples)].set_index('station').reindex(examples).dropna(how='all').reset_index()
        lines += ['### 예시 역', '', md(ex[['station', 'rep_10', 'rep_20', 'all_20', 'top']]), '']
        cov.drop(columns=['top']).to_csv(args.out / 'station_coverage.csv', index=False, encoding='utf-8-sig')
        draw_map(args.out, cov, pool, areas)

    (args.out / 'activity_pool.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    (args.out / 'pool_summary.json').write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps(summary, ensure_ascii=False))


if __name__ == '__main__':
    main()
