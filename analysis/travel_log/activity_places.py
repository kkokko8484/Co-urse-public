"""여행로그에서 '활동'(식당·카페가 아닌 곳)으로 사람들이 서울에서 실제로 간 곳을 뽑는다.

- 어떤 종류의 곳에서, 무엇을 했나 (쇼핑·관람·산책…)
- 구체적인 장소 이름: 서로 다른 여행자 MIN_TRAVELERS명 이상이 간 곳만
- 동네(구·동): 방문 MIN_AREA번 이상인 곳만
- 한 일 낱말: MIN_PHRASE번 이상 나온 것만

원본 줄은 출력하지 않는다 (AI Hub 이용 약관). 결과는 results/activity_places.md

    analysis/.venv/Scripts/python -I analysis/travel_log/activity_places.py --data "C:/Course Project/aihub_travel_log"
"""

import argparse
import re
import sys
from collections import Counter
from pathlib import Path

import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent))  # 같은 폴더의 analyze.py (우리 코드)
import analyze as base  # noqa: E402

MIN_TRAVELERS = 5
MIN_AREA = 10
MIN_PHRASE = 5

FINE_KIND = {
    '4': '거리·시장·쇼핑몰', '10': '상점', '3': '문화시설(전시·공연·영화)', '2': '역사·유적·종교', '1': '자연관광지',
    '7': '산책로·둘레길', '13': '체험 관광지', '6': '테마시설(놀이공원 등)', '5': '레저·스포츠', '8': '축제·행사', '12': '기타',
}
ACT = {'1': '먹기', '2': '쇼핑', '3': '체험·관람', '4': '구경·산책', '5': '휴식', '6': '기타', '7': '환승', '99': '없음'}
HOME = {'11': '서울', '41': '경기', '28': '인천'}


def neighborhood(lotno, road):
    """'서울 성동구 성수동2가 289-5' → ('성동구', '성수동'). 지번 주소가 없으면 구만."""
    for addr, has_dong in ((lotno, True), (road, False)):
        if not isinstance(addr, str):
            continue
        parts = addr.split()
        if len(parts) < 2 or not parts[0].startswith('서울'):
            continue
        gu = parts[1]
        dong = re.sub(r'\d+가$', '', parts[2]) if has_dong and len(parts) > 2 else '(동 모름)'
        dong = re.sub(r'(\D)\d+동$', r'\1동', dong)  # 역삼1동 → 역삼동
        return gu, dong
    return None, None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--data', required=True, type=Path)
    parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parent / 'results')
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')

    t = {k: base.load(args.data, k) for k in base.TABLES}
    v = base.build_visits(t)
    p = base.places_of(v)

    # 사는 곳 (여행객 표)
    home = (t['travel'][['TRAVEL_ID', 'TRAVELER_ID']].drop_duplicates('TRAVEL_ID')
            .merge(t['traveller'][['TRAVELER_ID', 'RESIDENCE_SGG_CD']].drop_duplicates('TRAVELER_ID'), on='TRAVELER_ID', how='left'))
    home['home'] = home['RESIDENCE_SGG_CD'].str[:2].map(HOME).fillna('그 밖')
    p = p.merge(home[['TRAVEL_ID', 'home']], on='TRAVEL_ID', how='left')

    # 그 방문지에서 한 일 (활동 표, 여러 개일 수 있다)
    act = t['activity']
    acts = (act.assign(a=act['ACTIVITY_TYPE_CD'].map(ACT))
            .groupby(['TRAVEL_ID', 'VISIT_AREA_ID'])['a'].agg(lambda s: sorted(set(s.dropna())))
            .rename('acts').reset_index())
    details = (act.groupby(['TRAVEL_ID', 'VISIT_AREA_ID'])['ACTIVITY_DTL']
               .agg(lambda s: ';'.join(s.dropna().astype(str))).rename('details').reset_index())
    p = p.merge(acts, on=['TRAVEL_ID', 'VISIT_AREA_ID'], how='left').merge(details, on=['TRAVEL_ID', 'VISIT_AREA_ID'], how='left')
    p['acts'] = p['acts'].apply(lambda x: x if isinstance(x, list) else [])

    a = p[p['seoul'] & (p['slot'] == '활동')].copy()
    a['fine'] = a['type'].map(FINE_KIND)
    a['name'] = a['POI_NM'].where(a['POI_NM'].fillna('').str.strip() != '', a['VISIT_AREA_NM']).fillna('').str.strip()
    a['key'] = a['name'].str.replace(r'\s+', '', regex=True).str.lower()
    gd = [neighborhood(l, r) for l, r in zip(a['LOTNO_ADDR'], a['ROAD_NM_ADDR'])]
    a['gu'] = [g for g, _ in gd]
    a['dong'] = [d for _, d in gd]

    groups = {
        '서울 전체': a,
        '친구·연인과': a[a['segment'] == '친구·연인'],
        '수도권 사는 사람': a[a['home'].isin(['서울', '경기', '인천'])],
    }

    out = ['# 서울에서 "활동"으로 간 곳 (자동 생성)', '', base.ATTRIBUTION, '',
           f'식당·카페가 아닌 장소 방문만 셌다. 장소 이름은 서로 다른 여행자 {MIN_TRAVELERS}명 이상이 간 곳만, '
           f'동네는 방문 {MIN_AREA}번 이상만 적었다.', '']

    # 0. 대상 수
    out += ['## 대상 수', '', base.md(pd.DataFrame([{k: len(df) for k, df in groups.items()}])), '',
            '사는 곳(여행 수): ' + str(home['home'].value_counts().to_dict()), '',
            f"POI 이름이 붙은 비율: {a['POI_NM'].notna().mean():.2f}", '']

    # 1. 종류별
    out += ['## 1. 어떤 종류의 곳에 갔나', '']
    for name, df in groups.items():
        rows = (df.groupby('fine').agg(방문=('fine', 'size'), 여행자=('TRAVEL_ID', 'nunique'),
                                       만족도=('dgs', 'mean'), 매우만족=('y5', 'mean'), 머문시간=('stay', 'median'))
                .sort_values('방문', ascending=False).reset_index())
        rows['비율'] = (rows['방문'] / rows['방문'].sum()).round(3)
        rows = rows[rows['방문'] >= base.MIN_N].round({'만족도': 2, '매우만족': 3})
        out += [f'### {name}', '', base.md(rows), '']

    # 2. 거기서 한 일
    out += ['## 2. 거기서 무엇을 했나 (방문 중 비율, 여러 개 가능, 서울 전체)', '']
    rows = []
    for fine, df in a.groupby('fine'):
        if len(df) < base.MIN_N:
            continue
        c = Counter(x for lst in df['acts'] for x in lst)
        rows.append({'종류': fine, '방문': len(df), **{k: round(c.get(k, 0) / len(df), 2) for k in ['구경·산책', '쇼핑', '체험·관람', '휴식', '먹기']}})
    out += [base.md(pd.DataFrame(rows).sort_values('방문', ascending=False)), '']

    # 3. 구체적인 장소
    def place_table(df, limit):
        g = df.groupby('key')
        rows = pd.DataFrame({
            '장소': g['name'].agg(lambda s: s.value_counts().index[0]),
            '종류': g['fine'].agg(lambda s: s.value_counts().index[0]),
            '여행자': g['TRAVEL_ID'].nunique(),
            '만족도': g['dgs'].mean().round(2),
            '매우만족': g['y5'].mean().round(2),
            '머문시간': g['stay'].median(),
            '주로 한 일': g['acts'].agg(lambda s: ', '.join(k for k, _ in Counter(x for lst in s for x in lst).most_common(2))),
            '동네': g.apply(lambda d: ' '.join(x for x in (d['gu'].mode().iat[0] if d['gu'].notna().any() else '',
                                                         d['dong'].mode().iat[0] if d['dong'].notna().any() else '') if x),
                            include_groups=False),
        })
        rows = rows[(rows['여행자'] >= MIN_TRAVELERS) & (rows.index != '')]
        return rows.sort_values(['여행자', '만족도'], ascending=False).head(limit).reset_index(drop=True)

    out += ['## 3. 많이 간 곳 (서울 전체, 여행자 수 순)', '', base.md(place_table(a, 60)), '']
    out += ['## 3-1. 친구·연인과 많이 간 곳', '', base.md(place_table(groups['친구·연인과'], 40)), '']
    out += ['## 3-2. 종류별로 많이 간 곳', '']
    for fine, df in a.groupby('fine'):
        table = place_table(df, 12)
        if len(table):
            out += [f'### {fine}', '', base.md(table.drop(columns=['종류'])), '']

    # 4. 동네
    nb = (a.dropna(subset=['gu']).groupby(['gu', 'dong'])
          .agg(방문=('gu', 'size'), 여행자=('TRAVEL_ID', 'nunique'), 만족도=('dgs', 'mean'))
          .round({'만족도': 2}).sort_values('방문', ascending=False).reset_index())
    nb = nb[nb['방문'] >= MIN_AREA].head(40)
    gu = (a.dropna(subset=['gu']).groupby('gu').agg(방문=('gu', 'size'), 여행자=('TRAVEL_ID', 'nunique'))
          .sort_values('방문', ascending=False).reset_index())
    out += ['## 4. 활동하러 간 동네', '', '### 구', '', base.md(gu[gu['방문'] >= MIN_AREA]), '',
            '### 동', '', base.md(nb.rename(columns={'gu': '구', 'dong': '동'})), '']

    # 5. 한 일 낱말
    out += ['## 5. 한 일로 적은 낱말 (활동 종류별)', '']
    for code in ['3', '4', '2', '5']:
        rows = act[act['ACTIVITY_TYPE_CD'] == code].merge(
            a[['TRAVEL_ID', 'VISIT_AREA_ID']], on=['TRAVEL_ID', 'VISIT_AREA_ID'])
        words = Counter(w.strip() for s in rows['ACTIVITY_DTL'].dropna() for w in str(s).split(';') if w.strip())
        top = [(w, n) for w, n in words.most_common(40) if n >= MIN_PHRASE]
        out += [f'### {ACT[code]}', '', ', '.join(f'{w}({n})' for w, n in top) or '(없음)', '']

    # 6. 앱 활동 검색어(lib/services/course_api_service.dart)에 해당하는 곳에 얼마나 갔나 (이름 낱말로 대략)
    app_words = {
        '미술관·갤러리·전시': r'미술관|갤러리|전시|아트센터|뮤지엄',
        '박물관·기념관': r'박물관|기념관|역사관',
        '공원·산책·한강': r'공원|숲|한강|둘레길|호수|청계천',
        '백화점·쇼핑몰·아울렛': r'백화점|몰|아울렛|더현대|타임스퀘어|스타필드',
        '소품샵·팝업·플래그십': r'소품|팝업|편집샵|플래그|공간와디즈',
        '공방·원데이클래스': r'공방|원데이|클래스',
        '보드게임·방탈출·오락실': r'보드게임|방탈출|오락실|게임|pc방|피씨방',
        '노래방·볼링·클라이밍': r'노래|볼링|클라이밍|당구',
        '영화관·공연장': r'cgv|메가박스|롯데시네마|영화|씨어터|극장|아트홀|공연',
        '서점·북카페': r'서점|문고|책방|북카페',
        '전망대·타워': r'전망대|타워|스카이',
        '식물원·수목원': r'식물원|수목원',
    }
    rows = []
    for label_, pattern in app_words.items():
        hit = a[a['name'].str.contains(pattern, case=False, regex=True)]
        rows.append({'검색어 묶음': label_, '방문': len(hit), '비율': round(len(hit) / len(a), 3),
                     '만족도': round(hit['dgs'].mean(), 2) if len(hit) else None})
    out += ['## 6. 앱 활동 검색어에 해당하는 곳에 간 비율 (이름 낱말로 대략, 서울 전체)', '',
            base.md(pd.DataFrame(rows).sort_values('방문', ascending=False)), '']

    # 7. 유명한 곳에 얼마나 몰리나
    travelers_per_place = a.groupby('key')['TRAVEL_ID'].transform('nunique')
    out += ['## 7. 유명한 곳에 몰리는 정도', '',
            f'- 서로 다른 여행자 {MIN_TRAVELERS}명 이상이 간 곳: {a.loc[travelers_per_place >= MIN_TRAVELERS, "key"].nunique()}곳, '
            f'활동 방문의 {(travelers_per_place >= MIN_TRAVELERS).mean():.0%}',
            f'- 2명 이상이 간 곳으로 넓히면 활동 방문의 {(travelers_per_place >= 2).mean():.0%}',
            f'- 장소 수 전체: {a["key"].nunique()}곳', '']

    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / 'activity_places.md').write_text('\n'.join(out) + '\n', encoding='utf-8')
    print('완료: activity_places.md')


if __name__ == '__main__':
    main()
