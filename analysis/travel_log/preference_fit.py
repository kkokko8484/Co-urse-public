"""여행로그로 '바란 것에 맞는 곳에 가면 더 만족하나'를 본다 (2026-12-07).

앱의 전제는 "사람이 바란 활동·취향에 맞춘 코스가 더 만족스럽다"이다. 실제 사람에게 써 보게 할 수 없어서,
실제 여행자가 매긴 만족도로 이 전제가 맞는지, 맞다면 얼마나 큰지 본다.

1. 목적 맞음: 방문지 종류가 그 여행의 목적(TRAVEL_PURPOSE, 미션 코드 여러 개)과 맞는가
   예) 목적에 '문화예술·공연·전시 관람'이 있고 문화시설에 감 → 맞음
       목적에 없는데 문화시설에 감 → 안 맞음 (같은 종류끼리 견준다)
2. 취향 맞음: 자연↔도시 취향(TRAVEL_STYL_1, 코드표 TSY로 뜻 확인)과 방문지가 맞는가
   (나머지 TRAVEL_STYL_2~8은 받은 파일에 뜻이 없어서 쓰지 않는다)

원본 줄은 출력하지 않는다. 집계만 results/preference_fit.md·preference_fit.json에 쓰고, 개수가 MIN_N 미만인 칸은 숨긴다.
(AI Hub 이용 약관: 원본을 다른 사람·해외로 넘기지 않기, 개인을 다시 알아내지 않기)

    analysis/.venv/Scripts/python -I analysis/travel_log/preference_fit.py --data "C:/Course Project/aihub_travel_log"
"""

import argparse
import json
import sys
from pathlib import Path

import numpy as np
import pandas as pd
import statsmodels.api as sm
import statsmodels.formula.api as smf

sys.path.insert(0, str(Path(__file__).resolve().parent))
from analyze import ATTRIBUTION, MIN_N, TABLES, build_visits, load, md, places_of  # noqa: E402

# 방문지 종류(VISIT_AREA_TYPE_CD) → 그 종류에 맞는 여행 목적(미션 코드, 코드표 MIS)
PURPOSE_OF_TYPE = {
    '4': '1', '10': '1',  # 상업지구(거리·시장·쇼핑시설)·상점 ← 쇼핑
    '6': '2',             # 테마시설(놀이공원 등) ← 테마파크·놀이시설·동식물원 방문
    '2': '3',             # 역사·유적·종교 시설 ← 역사 유적지 방문
    '5': '5',             # 레저·스포츠 시설 ← 야외 스포츠·레포츠 활동
    '3': '6',             # 문화 시설(공연장·영화관·전시관) ← 지역 문화예술·공연·전시 관람
    '8': '9',             # 지역 축제·행사 ← 지역 축제·이벤트 참가
    '13': '11',           # 체험 활동 관광지 ← 교육·체험 프로그램 참가
}
TYPE_NAME = {'4': '상업지구', '10': '상점', '6': '테마시설', '2': '역사·유적', '5': '레저·스포츠',
             '3': '문화시설', '8': '축제·행사', '13': '체험 관광지', '1': '자연관광지', '7': '산책로·둘레길'}
PURPOSE_NAME = {'1': '쇼핑', '2': '테마파크·놀이·동식물원', '3': '역사 유적지', '5': '야외 스포츠·레포츠',
                '6': '문화예술·공연·전시', '9': '축제·이벤트', '11': '교육·체험 프로그램'}

NATURE_TYPES = {'1', '7'}        # 자연관광지, 산책로·둘레길
CITY_TYPES = {'3', '4', '10'}     # 문화시설, 상업지구, 상점


def codes(s: pd.Series) -> pd.Series:
    return s.fillna('').str.split(';').map(lambda xs: frozenset(x.strip() for x in xs if x.strip()))


def prepare(t) -> pd.DataFrame:
    v = build_visits(t)
    p = places_of(v)
    travel = t['travel'][['TRAVEL_ID', 'TRAVELER_ID', 'TRAVEL_PURPOSE', 'TRAVEL_MISSION_CHECK']].drop_duplicates('TRAVEL_ID')
    style = t['traveller'][['TRAVELER_ID', 'TRAVEL_STYL_1']].drop_duplicates('TRAVELER_ID')
    travel = travel.merge(style, on='TRAVELER_ID', how='left').drop(columns='TRAVELER_ID')
    p = p.merge(travel, on='TRAVEL_ID', how='left')
    p['purposes'] = codes(p['TRAVEL_PURPOSE'])
    p['checks'] = codes(p['TRAVEL_MISSION_CHECK'])
    p['n_purposes'] = p['purposes'].map(len).clip(upper=8)
    p['rec5'] = (pd.to_numeric(p['RCMDTN_INTENTION'], errors='coerce') == 5).astype(float).where(
        pd.to_numeric(p['RCMDTN_INTENTION'], errors='coerce').notna())
    return p[p['dgs'].notna()].copy()


# ---------------------------------------------------------------- 1. 목적 맞음

def purpose_rows(p: pd.DataFrame) -> pd.DataFrame:
    a = p[p['type'].isin(PURPOSE_OF_TYPE)].copy()
    a['want'] = a['type'].map(PURPOSE_OF_TYPE)
    a['type_name'] = a['type'].map(TYPE_NAME)
    a['matched'] = np.array([w in s for w, s in zip(a['want'], a['purposes'])], dtype=int)
    a['matched_check'] = np.array([w in s for w, s in zip(a['want'], a['checks'])], dtype=int)
    return a


def share_table(df: pd.DataFrame, by: str, flag: str) -> pd.DataFrame:
    rows = []
    for key, g in df.groupby(by):
        row = {by: key}
        for val, name in ((1, '맞음'), (0, '안 맞음')):
            s = g[g[flag] == val]
            row[f'{name} n'] = len(s)
            row[f'{name} 매우만족'] = round(float(s['y5'].mean()), 3) if len(s) >= MIN_N else None
            row[f'{name} 평균점수'] = round(float(s['dgs'].mean()), 2) if len(s) >= MIN_N else None
        if row['맞음 매우만족'] is not None and row['안 맞음 매우만족'] is not None:
            row['차이(%p)'] = round((row['맞음 매우만족'] - row['안 맞음 매우만족']) * 100, 1)
        else:
            row['차이(%p)'] = None
        rows.append(row)
    return pd.DataFrame(rows)


def ame(df: pd.DataFrame, formula: str, term: str) -> dict:
    """'매우 만족' 확률이 [term] 때문에 몇 %p 바뀌는지 (평균 한계효과, 여행 단위로 묶은 표준오차)."""
    used = [c for c in ('y5', 'matched', 'fit', 'type_name', 'place', 'pref', 'companion', 'n_purposes', 'reason')
            if c in df.columns and c in formula]
    df = df.dropna(subset=used)
    if "Treatment('친구')" in formula and '친구' not in set(df['companion']):
        formula = formula.replace("C(companion, Treatment('친구'))", 'C(companion)')
    res = smf.logit(formula, df).fit(disp=False, cov_type='cluster', cov_kwds={'groups': df['TRAVEL_ID']})
    m = res.get_margeff(at='overall', dummy=True).summary_frame()
    row = m.loc[term]
    return {'n': int(res.nobs), 'ame_pp': round(float(row['dy/dx']) * 100, 1),
            'low_pp': round(float(row['Conf. Int. Low']) * 100, 1), 'high_pp': round(float(row['Cont. Int. Hi.']) * 100, 1),
            'p': round(float(row['Pr(>|z|)']), 4)}


def trip_fixed_effect(p: pd.DataFrame, flag_rows: pd.DataFrame, flag: str, y: str) -> dict:
    """같은 여행 안에서 견주기: 여행마다 평균을 빼고(여행 고정효과) 장소 종류를 맞춘 뒤 '맞음'의 차이.
    사람마다 점수를 후하게·짜게 주는 버릇을 지운다."""
    df = p[['TRAVEL_ID', 'type', y]].dropna().copy()
    df[flag] = 0
    df.loc[flag_rows.index.intersection(df.index), flag] = flag_rows.loc[flag_rows.index.intersection(df.index), flag]
    sizes = df.groupby('TRAVEL_ID')[flag].transform('size')
    df = df[sizes >= 2]
    dummies = pd.get_dummies(df['type'], prefix='t', drop_first=True, dtype=float)
    x = pd.concat([df[[flag]].astype(float), dummies], axis=1)
    yv = df[y].astype(float)
    xd = x - x.groupby(df['TRAVEL_ID']).transform('mean')
    yd = yv - yv.groupby(df['TRAVEL_ID']).transform('mean')
    keep = xd.columns[(xd.abs().sum() > 0)]
    res = sm.OLS(yd, xd[keep]).fit(cov_type='cluster', cov_kwds={'groups': df['TRAVEL_ID']})
    ci = res.conf_int().loc[flag]
    scale = 100 if y == 'y5' else 1
    varying = int((df.groupby('TRAVEL_ID')[flag].nunique() > 1).sum())
    return {'n': int(res.nobs), 'trips_with_both': varying, 'coef': round(float(res.params[flag]) * scale, 2),
            'low': round(float(ci[0]) * scale, 2), 'high': round(float(ci[1]) * scale, 2), 'p': round(float(res.pvalues[flag]), 4)}


# ---------------------------------------------------------------- 2. 자연↔도시 취향 맞음

def style_rows(p: pd.DataFrame) -> pd.DataFrame:
    s = p[p['type'].isin(NATURE_TYPES | CITY_TYPES)].copy()
    style = pd.to_numeric(s['TRAVEL_STYL_1'], errors='coerce')
    s['pref'] = np.select([style <= 3, style >= 5], ['자연 선호', '도시 선호'], default='중간')
    s = s[s['pref'] != '중간'].copy()
    s['place'] = np.where(s['type'].isin(NATURE_TYPES), '자연·산책로', '도시(문화·상업)')
    s['fit'] = (((s['place'] == '자연·산책로') & (s['pref'] == '자연 선호'))
                | ((s['place'] == '도시(문화·상업)') & (s['pref'] == '도시 선호'))).astype(int)
    return s


def style_table(s: pd.DataFrame) -> pd.DataFrame:
    rows = []
    for (place, pref), g in s.groupby(['place', 'pref']):
        rows.append({'장소': place, '취향': pref, 'n': len(g),
                     '매우만족': round(float(g['y5'].mean()), 3) if len(g) >= MIN_N else None,
                     '평균점수': round(float(g['dgs'].mean()), 2) if len(g) >= MIN_N else None})
    return pd.DataFrame(rows)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--data', required=True, type=Path, help='TL/csv, VL/csv가 든 폴더')
    parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parent / 'results')
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')
    args.out.mkdir(parents=True, exist_ok=True)

    t = {k: load(args.data, k) for k in TABLES}
    p = prepare(t)

    a = purpose_rows(p)
    a_seoul = a[a['seoul']]
    base = "y5 ~ matched + C(type_name) + C(companion, Treatment('친구')) + n_purposes"
    result = {
        'source': ATTRIBUTION,
        'purpose': {
            'rows': {'수도권': len(a), '서울': len(a_seoul)},
            'matched_share': round(float(a['matched'].mean()), 3),
            'raw': {'수도권': {'맞음': round(float(a.loc[a['matched'] == 1, 'y5'].mean()), 3),
                             '안 맞음': round(float(a.loc[a['matched'] == 0, 'y5'].mean()), 3)},
                    '서울': {'맞음': round(float(a_seoul.loc[a_seoul['matched'] == 1, 'y5'].mean()), 3),
                           '안 맞음': round(float(a_seoul.loc[a_seoul['matched'] == 0, 'y5'].mean()), 3)}},
            'logit_wide': ame(a, base, 'matched'),
            'logit_seoul': ame(a_seoul, base, 'matched'),
            'logit_wide_with_reason': ame(a, base + " + C(reason, Treatment('우연히'))", 'matched'),
            'logit_wide_check3': ame(a.assign(matched=a['matched_check']), base, 'matched'),
            'trip_fe_y5': trip_fixed_effect(p, a, 'matched', 'y5'),
            'trip_fe_dgs': trip_fixed_effect(p, a, 'matched', 'dgs'),
            'logit_wide_rec5': ame(a.dropna(subset=['rec5']).assign(y5=lambda d: d['rec5']), base, 'matched'),
        },
    }
    # 같이 간 사람별 (친구·연인 / 그 밖)
    by_seg = {}
    for seg, g in a.groupby('segment'):
        by_seg[seg] = ame(g, base, 'matched')
    result['purpose']['by_segment'] = by_seg

    s = style_rows(p)
    s_formula = "y5 ~ fit + C(place) + C(pref) + C(companion, Treatment('친구'))"
    result['style'] = {
        'rows': len(s),
        'logit_wide': ame(s, s_formula, 'fit'),
        'logit_seoul': ame(s[s['seoul']], s_formula, 'fit') if s['seoul'].sum() >= 200 else None,
    }

    (args.out / 'preference_fit.json').write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding='utf-8')

    pt_wide = share_table(a, 'type_name', 'matched')
    pt_seoul = share_table(a_seoul, 'type_name', 'matched')
    want_names = pd.DataFrame([{'방문지 종류': TYPE_NAME[k], '맞는 여행 목적': PURPOSE_NAME[v]} for k, v in PURPOSE_OF_TYPE.items()])
    pu = result['purpose']

    def line(r):
        return f"{r['ame_pp']:+.1f}%p (95% 범위 {r['low_pp']:+.1f}~{r['high_pp']:+.1f}, p={r['p']}, n={r['n']})"

    sections = [
        ('무엇을 견줬나', '방문지 종류와 그 종류에 맞는 여행 목적:\n\n' + md(want_names)
         + "\n\n'맞음' = 그 여행의 목적(여러 개 고름)에 맞는 목적이 있음. 같은 종류의 장소끼리 견준다."
         + f"\n\n대상 방문(만족도 있음): 수도권 {pu['rows']['수도권']}, 서울 {pu['rows']['서울']}. 맞음 비율 {pu['matched_share']}"),
        ("종류별 '매우 만족' 비율 — 수도권 (n이 작은 칸은 숨김)", md(pt_wide)),
        ("종류별 '매우 만족' 비율 — 서울", md(pt_seoul)),
        ("목적 맞음의 효과 ('매우 만족' 확률 변화, 종류·동반·목적 수를 맞춤)",
         '\n'.join([
             f"- 수도권: {line(pu['logit_wide'])}",
             f"- 서울: {line(pu['logit_seoul'])}",
             f"- 수도권, 고른 이유까지 맞춤: {line(pu['logit_wide_with_reason'])}",
             f"- 수도권, '미션 3개'(TRAVEL_MISSION_CHECK)로 맞음을 정할 때: {line(pu['logit_wide_check3'])}",
             f"- 수도권, 추천 의향 5점으로 볼 때: {line(pu['logit_wide_rec5'])}",
             f"- 같은 여행 안에서 견줌(여행 고정효과, '매우 만족'): {pu['trip_fe_y5']['coef']:+.1f}%p "
             f"(95% 범위 {pu['trip_fe_y5']['low']:+.1f}~{pu['trip_fe_y5']['high']:+.1f}, p={pu['trip_fe_y5']['p']}, "
             f"맞음·안 맞음이 함께 있는 여행 {pu['trip_fe_y5']['trips_with_both']}개)",
             f"- 같은 여행 안에서 견줌(점수 1~5): {pu['trip_fe_dgs']['coef']:+.2f}점 "
             f"(95% 범위 {pu['trip_fe_dgs']['low']:+.2f}~{pu['trip_fe_dgs']['high']:+.2f}, p={pu['trip_fe_dgs']['p']})",
         ] + [f"- 같이 간 사람 {k}: {line(r)}" for k, r in pu['by_segment'].items()])),
        ('자연↔도시 취향 맞음 (TRAVEL_STYL_1, 중간 4점은 뺌)', md(style_table(s))
         + f"\n\n취향 맞음의 효과('매우 만족', 장소·취향·동반을 맞춤): 수도권 {line(result['style']['logit_wide'])}"
         + (f"\n\n서울: {line(result['style']['logit_seoul'])}" if result['style']['logit_seoul'] else '')),
    ]
    text = ('# 바란 것에 맞는 곳에 가면 더 만족하나 — 여행로그 (자동 생성)\n\n' + ATTRIBUTION + '\n\n'
            + '\n\n'.join(f'## {h}\n\n{b}' for h, b in sections))
    (args.out / 'preference_fit.md').write_text(text + '\n', encoding='utf-8')
    print(json.dumps({k: v for k, v in result.items() if k != 'source'}, ensure_ascii=False, indent=1))


if __name__ == '__main__':
    main()
