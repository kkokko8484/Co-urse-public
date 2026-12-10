"""AI Hub 국내 여행로그(수도권, 2023)로 코스 규칙에 쓸 숫자를 뽑는다.

1. 장소 종류별 머문 시간, 도착 시각, 다음 장소 순서, 걸어서 옮긴 거리
2. '매우 만족'(5점)을 가르는 요인: 방문 단위 로지스틱 회귀 (+ 같은 식의 선형 회귀)
3. 하루 동선 단위 만족도: 선형 회귀

원본 줄은 출력하지 않는다. 결과는 집계만 results/에 쓰고, 개수가 MIN_N 미만인 칸은 숨긴다.
(AI Hub 이용 약관: 원본을 다른 사람·해외로 넘기지 않기, 개인을 다시 알아내지 않기)

    analysis/.venv/Scripts/python -I analysis/travel_log/analyze.py --data "C:/Course Project/aihub_travel_log"
"""

import argparse
import json
import sys
from pathlib import Path

import matplotlib

matplotlib.use('Agg')
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402
import pandas as pd  # noqa: E402
import statsmodels.formula.api as smf  # noqa: E402
from sklearn.metrics import roc_auc_score  # noqa: E402

MIN_N = 10
WALK_M_PER_MIN = 67  # 앱과 같은 걷기 속도 (lib/services/course_api_service.dart)
APP_MAX_HOP_M = round(20 * WALK_M_PER_MIN / 1.3)  # 앱: 도보 20분 → 직선 약 1,031m

TABLES = {
    'visit': 'tn_visit_area_info_방문지정보_E.csv',
    'travel': 'tn_travel_여행_E.csv',
    'traveller': 'tn_traveller_master_여행객 Master_E.csv',
    'companion': 'tn_companion_info_동반자정보_E.csv',
    'move': 'tn_move_his_이동내역_E.csv',
    'activity': 'tn_activity_his_활동내역_E.csv',
}

NOT_PLACE = {'9', '21', '22', '23', '24'}  # 역·터미널, 집, 친구집, 사무실, 숙소
KIND = {
    '3': '문화시설', '2': '역사·유적', '4': '쇼핑거리', '10': '쇼핑거리', '1': '자연·공원', '7': '자연·공원',
    '13': '체험·테마', '6': '체험·테마', '5': '체험·테마', '8': '축제·행사', '12': '기타',
}
KIND_ORDER = ['식당', '카페', '문화시설', '쇼핑거리', '역사·유적', '자연·공원', '체험·테마', '축제·행사', '기타']
SLOT_OF = {'식당': '식사', '카페': '카페'}  # 나머지는 '활동' (앱의 세 칸)
SLOTS = ['식사', '카페', '활동']

CAFE_NAME = (r'카페|커피|cafe|coffee|스타벅스|투썸|이디야|빽다방|메가커피|메가mgc|컴포즈|할리스|폴바셋|블루보틀|'
             r'커피빈|탐앤탐스|파스쿠찌|엔제리너스|디저트|베이커리|제과|빵집|도넛|케이크|와플|빙수|젤라또|아이스크림|찻집|다방|로스터')
CAFE_EAT = r'커피|아메리카노|라떼|카푸치노|에스프레소|음료|디저트|케이크|빙수|와플|마카롱|아이스크림|젤라또|스무디|에이드|빵'
MEAL_EAT = (r'밥|국|면|고기|찌개|탕|정식|파스타|피자|버거|치킨|회|초밥|돈까스|돈가스|덮밥|냉면|칼국수|김밥|떡볶이|바베큐|삼겹|'
            r'갈비|식사|점심|저녁|아침|한식|중식|일식|양식|분식|족발|보쌈|곱창|만두|쌀국수|카레|스테이크|샐러드|순대')

MODE = {'15': '도보', '14': '기타', '1': '자동차·택시', '2': '자동차·택시', '3': '자동차·택시', '4': '자동차·택시'}
REASON = {'2': '온라인 평가', '1': '유명·핫플', '3': '유명·핫플', '5': '지인 추천', '4': '과거 경험',
          '6': '가기 편해서', '9': '우연히'}

ATTRIBUTION = ('이 분석은 과학기술정보통신부의 재원으로 한국지능정보사회진흥원의 지원을 받아 구축된 '
               '「국내 여행로그 데이터(수도권) (2023)」(AI Hub)을 활용했습니다.')


def load(root: Path, key: str) -> pd.DataFrame:
    frames = []
    for split in ('TL', 'VL'):
        df = pd.read_csv(root / split / 'csv' / TABLES[key], encoding='utf-8-sig', dtype=str)
        df['split'] = split
        frames.append(df)
    return pd.concat(frames, ignore_index=True)


def haversine_m(lat1, lng1, lat2, lng2):
    lat1, lng1, lat2, lng2 = (np.radians(np.asarray(a, dtype=float)) for a in (lat1, lng1, lat2, lng2))
    a = np.sin((lat2 - lat1) / 2) ** 2 + np.cos(lat1) * np.cos(lat2) * np.sin((lng2 - lng1) / 2) ** 2
    return 6_371_000 * 2 * np.arcsin(np.sqrt(a))


def companion_types(t) -> pd.DataFrame:
    rels = t['companion'].groupby('TRAVEL_ID')['REL_CD'].agg(lambda s: set(s.dropna()))
    travel = t['travel'][['TRAVEL_ID', 'TRAVELER_ID']].drop_duplicates('TRAVEL_ID')
    travel = travel.merge(t['traveller'][['TRAVELER_ID', 'TRAVEL_COMPANIONS_NUM']].drop_duplicates('TRAVELER_ID'),
                          on='TRAVELER_ID', how='left')

    def kind(travel_id, num):
        r = rels.get(travel_id, set())
        if '8' in r:
            return '연인'
        if '7' in r:
            return '친구'
        if r & {'1', '2', '3', '4', '5', '6'}:
            return '가족'
        if not r and num == '0':
            return '혼자'
        return '기타'

    travel['companion'] = [kind(a, b) for a, b in zip(travel['TRAVEL_ID'], travel['TRAVEL_COMPANIONS_NUM'])]
    return travel[['TRAVEL_ID', 'companion']]


def build_visits(t) -> pd.DataFrame:
    v = t['visit'].copy()
    v['order'] = pd.to_numeric(v['VISIT_ORDER'], errors='coerce')
    for src, dst in (('X_COORD', 'x'), ('Y_COORD', 'y'), ('RESIDENCE_TIME_MIN', 'stay'), ('DGSTFN', 'dgs')):
        v[dst] = pd.to_numeric(v[src], errors='coerce')
    v['type'] = v['VISIT_AREA_TYPE_CD']

    moves = (t['move'][['TRAVEL_ID', 'END_VISIT_AREA_ID', 'END_DT_MIN', 'MVMN_CD_1']]
             .rename(columns={'END_VISIT_AREA_ID': 'VISIT_AREA_ID'})
             .drop_duplicates(['TRAVEL_ID', 'VISIT_AREA_ID']))
    v = v.merge(moves, on=['TRAVEL_ID', 'VISIT_AREA_ID'], how='left')
    act = t['activity']
    eat = (act[act['ACTIVITY_TYPE_CD'] == '1'].groupby(['TRAVEL_ID', 'VISIT_AREA_ID'])['ACTIVITY_DTL']
           .agg(lambda s: ';'.join(s.dropna().astype(str))).rename('eat').reset_index())
    v = v.merge(eat, on=['TRAVEL_ID', 'VISIT_AREA_ID'], how='left')
    v = v.merge(companion_types(t), on='TRAVEL_ID', how='left')
    v = v.sort_values(['TRAVEL_ID', 'order']).reset_index(drop=True)

    v['arrive'] = pd.to_datetime(v['END_DT_MIN'], format='%Y-%m-%d %H:%M', errors='coerce')
    v['mode'] = v['MVMN_CD_1'].map(lambda c: MODE.get(c, '대중교통') if isinstance(c, str) else '기타')

    # 종류: 식당/카페(11)는 이름이나 먹은 것으로 나눈다
    kind = v['type'].map(KIND)
    food = v['type'] == '11'
    name_cafe = v['VISIT_AREA_NM'].fillna('').str.contains(CAFE_NAME, case=False, regex=True)
    eat_txt = v['eat'].fillna('')
    eat_cafe = eat_txt.str.contains(CAFE_EAT, regex=True) & ~eat_txt.str.contains(MEAL_EAT, regex=True)
    kind = kind.where(~food, np.where(name_cafe | eat_cafe, '카페', '식당'))
    v['kind'] = kind
    v['is_place'] = ~v['type'].isin(NOT_PLACE)
    v['slot'] = v['kind'].map(lambda k: SLOT_OF.get(k, '활동'))

    addr = v['ROAD_NM_ADDR'].fillna(v['LOTNO_ADDR'])
    in_box = v['x'].between(126.76, 127.19) & v['y'].between(37.41, 37.72)
    v['seoul'] = addr.str.startswith('서울').fillna(False).astype(bool) | (addr.isna() & in_box)

    # 앞 방문지(같은 여행)에서 온 직선거리. 앞이 같은 날의 장소일 때만 '장소 사이 이동'으로 본다.
    g = v.groupby('TRAVEL_ID')
    v['hop_m'] = haversine_m(g['y'].shift(), g['x'].shift(), v['y'], v['x'])
    v['place_hop'] = (g['is_place'].shift().fillna(False).astype(bool) & v['is_place']
                      & (g['VISIT_START_YMD'].shift() == v['VISIT_START_YMD']))
    return v


def places_of(v: pd.DataFrame) -> pd.DataFrame:
    p = v[v['is_place']].copy()
    p['day'] = p['VISIT_START_YMD']
    day = p.groupby(['TRAVEL_ID', 'day'])
    p['idx'] = day.cumcount() + 1
    p['n_day'] = day['idx'].transform('max')
    p['next_slot'] = day['slot'].shift(-1).fillna('끝')
    p['y5'] = (p['dgs'] == 5).astype(float).where(p['dgs'].notna())
    p['walk_km'] = np.where(p['place_hop'] & (p['mode'] == '도보'), p['hop_m'] / 1000, 0.0)
    p['walk_km'] = p['walk_km'].clip(0, 3)
    p['hop_km'] = (p['hop_m'] / 1000).where(p['place_hop'])
    hour = p['arrive'].dt.hour
    p['tod'] = pd.cut(hour, [-1, 10, 13, 16, 20, 24], labels=['오전', '점심', '오후', '저녁', '밤']).astype(str)
    p.loc[hour.isna(), 'tod'] = '모름'
    p['order_b'] = p['idx'].clip(upper=4).astype(int).astype(str).replace({'4': '4+'})
    p['reason'] = p['VISIT_CHC_REASON_CD'].map(lambda c: REASON.get(c, '기타') if isinstance(c, str) else '기타')
    p['revisit'] = (p['REVISIT_YN'] == 'Y').astype(int)
    p['weekend'] = (pd.to_datetime(p['day'], errors='coerce').dt.day_of_week >= 5).astype(int)
    p['segment'] = np.where(p['companion'].isin(['친구', '연인']), '친구·연인', '그 밖')
    return p


def hide_small(df: pd.DataFrame, n_col='n') -> pd.DataFrame:
    return df[df[n_col] >= MIN_N]


def dwell_table(p: pd.DataFrame) -> pd.DataFrame:
    groups = {
        '서울·친구/연인': p[p['seoul'] & (p['segment'] == '친구·연인')],
        '서울 전체': p[p['seoul']],
        '수도권 전체': p,
    }
    rows = []
    for name, df in groups.items():
        for kind, s in df.dropna(subset=['stay']).groupby('kind')['stay']:
            rows.append({'group': name, 'kind': kind, 'n': len(s), 'p25': s.quantile(.25),
                         'median': s.median(), 'p75': s.quantile(.75), 'mean': round(s.mean(), 1)})
    out = hide_small(pd.DataFrame(rows))
    out['kind'] = pd.Categorical(out['kind'], KIND_ORDER, ordered=True)
    return out.sort_values(['group', 'kind'])


def arrival_hours(p: pd.DataFrame) -> pd.DataFrame:
    df = p[p['seoul'] & p['arrive'].notna()]
    hours = df['arrive'].dt.hour.clip(7, 23)
    table = pd.crosstab(hours, df['slot'])
    return table.reindex(columns=SLOTS)


def transitions(p: pd.DataFrame):
    df = p[p['seoul'] & (p['segment'] == '친구·연인')]
    counts = pd.crosstab(df['slot'], df['next_slot']).reindex(index=SLOTS, columns=SLOTS + ['끝'], fill_value=0)
    probs = counts.div(counts.sum(axis=1), axis=0).round(3)
    pair = {'식사→카페': int(counts.loc['식사', '카페']), '카페→식사': int(counts.loc['카페', '식사'])}
    first = df[df['idx'] == 1]['slot'].value_counts().reindex(SLOTS, fill_value=0)
    return counts, probs, pair, first


def walk_hops(p: pd.DataFrame) -> pd.DataFrame:
    rows = []
    for name, df in (('서울·친구/연인', p[p['seoul'] & (p['segment'] == '친구·연인')]), ('서울 전체', p[p['seoul']])):
        for mode, s in df[df['place_hop']].groupby('mode')['hop_m']:
            s = s.dropna()
            s = s[s < 50_000]
            if len(s) < MIN_N:
                continue
            rows.append({'group': name, 'mode': mode, 'n': len(s), 'p50': round(s.median()), 'p75': round(s.quantile(.75)),
                         'p90': round(s.quantile(.9)), 'within_app_max': round(float((s <= APP_MAX_HOP_M).mean()), 3)})
    return pd.DataFrame(rows)


VISIT_FORMULA = ("{y} ~ C(kind, Treatment('식당')) + C(reason, Treatment('우연히')) + C(order_b, Treatment('1'))"
                 " + C(tod, Treatment('점심')) + C(mode, Treatment('도보')) + walk_km"
                 " + C(companion, Treatment('친구')) + revisit + weekend")


VISIT_COLS = ['dgs', 'y5', 'kind', 'reason', 'order_b', 'tod', 'mode', 'walk_km', 'companion', 'revisit', 'weekend']


def visit_models(p: pd.DataFrame):
    df = p[p['seoul']].dropna(subset=VISIT_COLS).copy()
    groups = df['TRAVEL_ID']
    logit = smf.logit(VISIT_FORMULA.format(y='y5'), df).fit(disp=False, cov_type='cluster', cov_kwds={'groups': groups})
    ols = smf.ols(VISIT_FORMULA.format(y='dgs'), df).fit(cov_type='cluster', cov_kwds={'groups': groups})
    margins = logit.get_margeff(at='overall', dummy=True).summary_frame()

    # 학습용(TL)으로 맞추고 검증용(VL)으로 확인
    tl, vl = df[df['split'] == 'TL'], df[df['split'] == 'VL']
    fit_tl = smf.logit(VISIT_FORMULA.format(y='y5'), tl).fit(disp=False)
    kind_only = smf.logit("y5 ~ C(kind, Treatment('식당'))", tl).fit(disp=False)
    check = {
        'rows_all': len(df), 'rows_tl': len(tl), 'rows_vl': len(vl),
        'share_5_points': round(float(df['y5'].mean()), 3),
        'auc_vl_full': round(float(roc_auc_score(vl['y5'], fit_tl.predict(vl))), 3),
        'auc_vl_kind_only': round(float(roc_auc_score(vl['y5'], kind_only.predict(vl))), 3),
        'pseudo_r2': round(float(logit.prsquared), 3),
        'ols_r2': round(float(ols.rsquared), 3),
    }

    # 수도권 전체로 다시 맞춰 보기 (서울만의 결과가 흔들리는지)
    wide = p.dropna(subset=VISIT_COLS)
    logit_wide = smf.logit(VISIT_FORMULA.format(y='y5'), wide).fit(
        disp=False, cov_type='cluster', cov_kwds={'groups': wide['TRAVEL_ID']})
    margins_wide = logit_wide.get_margeff(at='overall', dummy=True).summary_frame()
    return margins, ols, check, margins_wide


def day_table(p: pd.DataFrame) -> pd.DataFrame:
    df = p[p['dgs'].notna()]
    day = df.groupby(['TRAVEL_ID', 'day'])
    meal_cafe = ((df['slot'] == '식사') & (df['next_slot'] == '카페')).groupby([df['TRAVEL_ID'], df['day']]).any()
    out = pd.DataFrame({
        'mean_dgs': day['dgs'].mean(),
        'share5': day['y5'].mean(),
        'n_places': day['idx'].max(),
        'walk_km': day['walk_km'].sum().clip(upper=10),
        'max_hop_km': day['hop_km'].max().fillna(0).clip(upper=30),
        'has_culture': day['kind'].agg(lambda s: int((s == '문화시설').any())),
        'meal_then_cafe': meal_cafe.astype(int),
        'all_seoul': day['seoul'].all(),
        'companion': day['companion'].first(),
        'weekend': day['weekend'].first(),
        'split': day['split'].first(),
    }).reset_index()
    out['n_b'] = out['n_places'].clip(upper=5).astype(int).astype(str).replace({'5': '5+'})
    return out


DAY_FORMULA = ("mean_dgs ~ C(n_b, Treatment('3')) + walk_km + max_hop_km + meal_then_cafe + has_culture"
               " + C(companion, Treatment('친구')) + weekend")


def day_models(days: pd.DataFrame):
    days = days.dropna(subset=['mean_dgs', 'n_b', 'walk_km', 'max_hop_km', 'companion', 'weekend'])
    seoul = days[days['all_seoul'] & (days['n_places'] >= 2)]
    ols = smf.ols(DAY_FORMULA, seoul).fit(cov_type='cluster', cov_kwds={'groups': seoul['TRAVEL_ID']})
    wide = days[days['n_places'] >= 2]
    ols_wide = smf.ols(DAY_FORMULA, wide).fit(cov_type='cluster', cov_kwds={'groups': wide['TRAVEL_ID']})
    by_n = (days[days['all_seoul']].groupby('n_b')
            .agg(n=('mean_dgs', 'size'), mean_dgs=('mean_dgs', 'mean'), share5=('share5', 'mean'))
            .round(3).reset_index())
    return ols, ols_wide, hide_small(by_n)


def coef_table(res) -> pd.DataFrame:
    ci = res.conf_int()
    return pd.DataFrame({'coef': res.params, 'low': ci[0], 'high': ci[1], 'p': res.pvalues}).round(4)


def term_md(df: pd.DataFrame) -> str:
    return md(df.rename(index=label).rename_axis('항목').reset_index())


def tidy_margins(m: pd.DataFrame) -> pd.DataFrame:
    m = m.rename(columns={'dy/dx': 'ame', 'Std. Err.': 'se', 'Pr(>|z|)': 'p',
                          'Conf. Int. Low': 'low', 'Cont. Int. Hi.': 'high'})[['ame', 'low', 'high', 'p']]
    return m.round(4)


TERM_NAMES = {
    'kind': '장소', 'reason': '고른 이유', 'order_b': '몇 번째', 'tod': '시간대', 'mode': '이동', 'companion': '동반',
    'n_b': '하루 장소 수', 'walk_km': '걸은 거리(1km당)', 'revisit': '전에 가 본 곳', 'weekend': '주말',
    'max_hop_km': '가장 먼 이동(1km당)', 'meal_then_cafe': '식사 바로 뒤 카페', 'has_culture': '문화시설 포함',
}


def label(term: str) -> str:
    """C(kind, Treatment('식당'))[T.카페] → 장소: 카페"""
    if '[T.' in term:
        var = term.split('(')[1].split(',')[0]
        return f"{TERM_NAMES.get(var, var)}: {term.split('[T.')[1].rstrip(']')}"
    return TERM_NAMES.get(term, term)


def charts(out: Path, dwell: pd.DataFrame, hours: pd.DataFrame, p: pd.DataFrame, margins: pd.DataFrame):
    plt.rcParams['font.family'] = 'Malgun Gothic'
    plt.rcParams['axes.unicode_minus'] = False

    # 1. 머문 시간
    d = dwell[dwell['group'] == '서울·친구/연인'].sort_values('kind', ascending=False)
    fig, ax = plt.subplots(figsize=(7, 4))
    ax.barh(d['kind'].astype(str), d['median'], color='#5B7FFF', alpha=.85)
    ax.errorbar(d['median'], d['kind'].astype(str), xerr=[d['median'] - d['p25'], d['p75'] - d['median']],
                fmt='none', ecolor='#333', capsize=3, lw=1)
    for _, r in d.iterrows():
        ax.text(r['p75'] + 4, str(r['kind']), f"{int(r['median'])}분 (n={r['n']})", va='center', fontsize=8)
    ax.set_xlabel('머문 시간(분) — 막대: 중앙값, 선: 25~75%')
    ax.set_title('장소 종류별 머문 시간 (서울, 친구·연인)')
    ax.set_xlim(0, max(d['p75'].max() + 70, 200))
    fig.tight_layout()
    fig.savefig(out / 'dwell.png', dpi=150)
    plt.close(fig)

    # 2. 도착 시각
    share = hours.div(hours.sum(axis=0), axis=1)
    fig, ax = plt.subplots(figsize=(7, 3.6))
    for slot, color in zip(SLOTS, ('#E4572E', '#8C5E3C', '#2E86AB')):
        ax.plot(share.index, share[slot] * 100, marker='o', ms=3, label=slot, color=color)
    ax.set_xticks(range(7, 24))
    ax.set_xticklabels([f'{h}' if h < 23 else '23+' for h in range(7, 24)], fontsize=8)
    ax.set_xlabel('도착 시각(시)')
    ax.set_ylabel('그 칸 방문 중 비율(%)')
    ax.set_title('언제 도착했나 (서울 전체)')
    ax.legend()
    fig.tight_layout()
    fig.savefig(out / 'arrival_hours.png', dpi=150)
    plt.close(fig)

    # 3. 걸어서 옮긴 거리
    walk = p[p['seoul'] & p['place_hop'] & (p['mode'] == '도보')]['hop_m'].dropna()
    walk = walk[walk < 5000]
    fig, ax = plt.subplots(figsize=(7, 3.6))
    ax.hist(walk, bins=50, color='#5B7FFF', alpha=.85)
    top = ax.get_ylim()[1]
    for value, text, style, height in ((walk.median(), f'중앙값 {walk.median():,.0f}m', '-', .92),
                                       (walk.quantile(.9), f'90%가 {walk.quantile(.9):,.0f}m 안', '--', .78),
                                       (APP_MAX_HOP_M, f'앱 기준(도보 20분) {APP_MAX_HOP_M:,}m', ':', .64)):
        ax.axvline(value, color='#333', ls=style, lw=1)
        ax.text(value, top * height, ' ' + text, fontsize=8, backgroundcolor='white')
    ax.set_xlabel('앞 장소에서 걸어서 온 직선거리(m)')
    ax.set_title(f'장소 사이 걸어서 옮긴 거리 (서울, n={len(walk):,})')
    fig.tight_layout()
    fig.savefig(out / 'walk_hops.png', dpi=150)
    plt.close(fig)

    # 4. '매우 만족' 확률에 주는 영향
    m = margins.copy()
    m.index = [label(i) for i in m.index]
    m = m[~m.index.str.endswith(': 기타')]  # 작은 '기타' 묶음은 그림에서만 뺀다 (표에는 있다)
    m = m.sort_values('ame')
    fig, ax = plt.subplots(figsize=(7, max(4, len(m) * .28)))
    colors = ['#2E7D32' if lo > 0 else '#C62828' if hi < 0 else '#9E9E9E' for lo, hi in zip(m['low'], m['high'])]
    ax.errorbar(m['ame'] * 100, range(len(m)), xerr=[(m['ame'] - m['low']) * 100, (m['high'] - m['ame']) * 100],
                fmt='none', ecolor=colors, lw=1.2)
    ax.scatter(m['ame'] * 100, range(len(m)), c=colors, s=14, zorder=3)
    ax.axvline(0, color='#333', lw=.8)
    ax.set_yticks(range(len(m)))
    ax.set_yticklabels(m.index, fontsize=8)
    ax.set_xlabel("'매우 만족'(5점) 확률 변화 (%p, 95% 구간) — 초록: 올림, 빨강: 내림, 회색: 확실하지 않음")
    ax.set_title('무엇이 매우 만족을 가르나 (서울, 방문 단위)\n'
                 '기준: 식당 · 지나가다 우연히 · 1번째 · 점심 · 도보 · 친구', fontsize=10)
    fig.tight_layout()
    fig.savefig(out / 'satisfaction_effects.png', dpi=150)
    plt.close(fig)


def md(df: pd.DataFrame) -> str:
    cols = [str(c) for c in df.columns]
    lines = ['| ' + ' | '.join(cols) + ' |', '|' + '---|' * len(cols)]
    for _, row in df.iterrows():
        lines.append('| ' + ' | '.join('' if pd.isna(x) else str(x) for x in row.tolist()) + ' |')
    return '\n'.join(lines)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--data', required=True, type=Path, help='TL/csv, VL/csv가 든 폴더')
    parser.add_argument('--out', type=Path, default=Path(__file__).resolve().parent / 'results')
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')
    args.out.mkdir(parents=True, exist_ok=True)

    t = {k: load(args.data, k) for k in TABLES}
    v = build_visits(t)
    p = places_of(v)

    food = p[p['type'] == '11']
    split_check = {'식당': int((food['kind'] == '식당').sum()), '카페': int((food['kind'] == '카페').sum())}
    segment_counts = {
        '장소 방문(수도권)': len(p), '서울': int(p['seoul'].sum()),
        '서울·친구/연인': int((p['seoul'] & (p['segment'] == '친구·연인')).sum()),
        '동반 유형(여행 수)': v.drop_duplicates('TRAVEL_ID')['companion'].value_counts().to_dict(),
    }

    dwell = dwell_table(p)
    hours = arrival_hours(p)
    counts, probs, pair, first = transitions(p)
    hops = walk_hops(p)
    margins, visit_ols, check, margins_wide = visit_models(p)
    days = day_table(p)
    day_ols, day_ols_wide, by_n = day_models(days)

    margins_t = tidy_margins(margins)
    margins_wide_t = tidy_margins(margins_wide)
    charts(args.out, dwell, hours, p, margins_t)

    seg = dwell[dwell['group'] == '서울·친구/연인']
    walk_seoul = hops[(hops['group'] == '서울 전체') & (hops['mode'] == '도보')]
    params = {
        'source': ATTRIBUTION,
        'segment': segment_counts,
        'cafeSplit': split_check,
        'dwellMinutes': {str(r['kind']): {'median': r['median'], 'p25': r['p25'], 'p75': r['p75'], 'n': int(r['n'])}
                         for _, r in seg.iterrows()},
        'nextSlot': {s: {k: float(x) for k, x in probs.loc[s].items()} for s in SLOTS},
        'mealCafeOrder': pair,
        'firstSlot': {k: int(x) for k, x in first.items()},
        'walkHopMeters': walk_seoul.drop(columns=['group', 'mode']).to_dict('records')[0] if len(walk_seoul) else None,
        'appMaxHopMeters': APP_MAX_HOP_M,
        'satisfactionCheck': check,
        'veryHappyEffects': {label(i): r.to_dict() for i, r in margins_t.iterrows()},
        'dayModel': {label(i): r.to_dict() for i, r in coef_table(day_ols).iterrows()},
        'dayModelN': int(day_ols.nobs),
        'satisfactionByPlaces': by_n.to_dict('records'),
    }
    (args.out / 'course_params.json').write_text(json.dumps(params, ensure_ascii=False, indent=2), encoding='utf-8')

    sections = [
        ('대상 수', md(pd.DataFrame([{k: v for k, v in segment_counts.items() if not isinstance(v, dict)}]))
         + '\n\n동반 유형(여행 수): ' + json.dumps(segment_counts['동반 유형(여행 수)'], ensure_ascii=False)
         + '\n\n식당/카페 나누기: ' + json.dumps(split_check, ensure_ascii=False)),
        ('머문 시간(분)', md(dwell)),
        ('도착 시각 (서울 전체, 방문 수)', md(hours.reset_index().rename(columns={'arrive': '시'}))),
        ('다음 칸 (서울·친구/연인, 비율)', md(probs.reset_index()) + '\n\n개수\n\n' + md(counts.reset_index())
         + f'\n\n바로 이어진 순서: {pair}\n\n하루 첫 칸: {first.to_dict()}'),
        ('장소 사이 이동 직선거리(m)', md(hops) + f'\n\n앱 기준(도보 20분 → 직선): {APP_MAX_HOP_M}m'),
        ("'매우 만족' 확률 변화 — 서울 (평균 한계효과, 기준: 식당·우연히·1번째·점심·도보·친구)", term_md(margins_t)
         + '\n\n확인: ' + json.dumps(check, ensure_ascii=False)),
        ("'매우 만족' 확률 변화 — 수도권 전체", term_md(margins_wide_t)),
        ('만족도 점수(1~5) 선형 회귀 — 서울', term_md(coef_table(visit_ols))
         + f'\n\nR² = {visit_ols.rsquared:.3f}, n = {int(visit_ols.nobs)}'),
        ('하루 동선 평균 만족도 — 서울 (선형 회귀, 기준: 하루 3곳·친구)', term_md(coef_table(day_ols))
         + f'\n\nR² = {day_ols.rsquared:.3f}, n = {int(day_ols.nobs)}'),
        ('하루 동선 평균 만족도 — 수도권 전체', term_md(coef_table(day_ols_wide))
         + f'\n\nR² = {day_ols_wide.rsquared:.3f}, n = {int(day_ols_wide.nobs)}'),
        ('하루 장소 수별 만족도 (서울)', md(by_n)),
    ]
    text = '# 여행로그 분석 표 (자동 생성)\n\n' + ATTRIBUTION + '\n\n' + '\n\n'.join(f'## {h}\n\n{b}' for h, b in sections)
    (args.out / 'tables.md').write_text(text + '\n', encoding='utf-8')
    print('완료:', ', '.join(sorted(f.name for f in args.out.iterdir())))


if __name__ == '__main__':
    main()
