"""AI Hub 국내 여행로그(수도권, 2023) 데이터 모양 살펴보기.

원본 줄은 출력하지 않고 개수·분포·형식만 출력한다 (AI Hub 이용 약관: 원본을 다른 사람·해외로 넘기지 않기).

    python -I explore.py --data "C:/Course Project/aihub_travel_log"
"""

import argparse
import re
from pathlib import Path

import pandas as pd

TABLES = {
    'visit': 'tn_visit_area_info_방문지정보_E.csv',
    'travel': 'tn_travel_여행_E.csv',
    'traveller': 'tn_traveller_master_여행객 Master_E.csv',
    'companion': 'tn_companion_info_동반자정보_E.csv',
    'move': 'tn_move_his_이동내역_E.csv',
    'activity': 'tn_activity_his_활동내역_E.csv',
    'codeb': 'tc_codeb_코드B.csv',
}


def load(root: Path, key: str) -> pd.DataFrame:
    frames = []
    for split in ('TL', 'VL'):
        path = root / split / 'csv' / TABLES[key]
        df = pd.read_csv(path, encoding='utf-8-sig', dtype=str)
        df['_split'] = split
        frames.append(df)
    return pd.concat(frames, ignore_index=True)


def shape_of(values: pd.Series) -> pd.Series:
    """값 대신 형식만: 숫자는 d, 글자는 a."""
    def pattern(v):
        if pd.isna(v):
            return '(빈칸)'
        return re.sub(r'\d', 'd', re.sub(r'[A-Za-z가-힣]', 'a', str(v)))
    return values.map(pattern).value_counts().head(5)


def codes(codeb: pd.DataFrame, group: str) -> dict:
    rows = codeb[codeb['cd_a'] == group].drop_duplicates('cd_b')
    return dict(zip(rows['cd_b'], rows['cd_nm']))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--data', required=True, type=Path)
    root = parser.parse_args().data

    t = {k: load(root, k) for k in TABLES}
    vis_names = codes(t['codeb'], 'VIS')
    rel_names = codes(t['codeb'], 'TCR')
    mov_names = codes(t['codeb'], 'MOV')

    print('== 표별 줄 수 (TL / VL)')
    for k, df in t.items():
        if k == 'codeb':
            continue
        counts = df['_split'].value_counts()
        print(f'  {k}: {counts.get("TL", 0)} / {counts.get("VL", 0)}')

    v = t['visit']
    print('\n== 방문지 유형')
    for code, n in v['VISIT_AREA_TYPE_CD'].value_counts().items():
        print(f'  {code} {vis_names.get(code, "?")}: {n}')

    print('\n== 만족도(DGSTFN) 분포')
    print(v['DGSTFN'].value_counts(dropna=False).sort_index().to_string())
    filled = v.assign(has=v['DGSTFN'].notna()).groupby('VISIT_AREA_TYPE_CD')['has'].mean()
    print('  유형별 만족도 채워진 비율:', {k: round(x, 2) for k, x in filled.items()})

    print('\n== 재방문 의향 / 추천 의향 분포')
    print(v['REVISIT_INTENTION'].value_counts(dropna=False).sort_index().to_dict())
    print(v['RCMDTN_INTENTION'].value_counts(dropna=False).sort_index().to_dict())

    print('\n== 체류 시간(분)')
    res = pd.to_numeric(v['RESIDENCE_TIME_MIN'], errors='coerce')
    print('  빈칸 비율:', round(res.isna().mean(), 3))
    q = v.assign(res=res).groupby('VISIT_AREA_TYPE_CD')['res'].describe()[['count', '25%', '50%', '75%']]
    q.index = [f'{i} {vis_names.get(i, "?")}' for i in q.index]
    print(q.to_string())

    print('\n== 형식만 보기')
    for col in ('SGG_CD', 'VISIT_START_YMD', 'X_COORD', 'VISIT_ORDER'):
        print(f'  {col}:', shape_of(v[col]).to_dict())
    m = t['move']
    for col in ('START_DT_MIN', 'END_DT_MIN', 'MVMN_CD_1'):
        print(f'  move.{col}:', shape_of(m[col]).to_dict())
    tr = t['travel']
    for col in ('TRAVEL_START_YMD', 'TRAVEL_PURPOSE', 'TRAVEL_MISSION_CHECK'):
        print(f'  travel.{col}:', shape_of(tr[col]).to_dict())

    print('\n== 시도(지역 코드 앞 2자리)')
    print(v['SGG_CD'].str[:2].value_counts(dropna=False).head(6).to_dict())

    print('\n== 여행 기간(일)')
    days = (pd.to_datetime(tr['TRAVEL_END_YMD'], errors='coerce') - pd.to_datetime(tr['TRAVEL_START_YMD'], errors='coerce')).dt.days + 1
    print(days.value_counts(dropna=False).sort_index().head(8).to_dict())

    print('\n== 동반 상황 (여행객 표)')
    print(t['traveller']['TRAVEL_STATUS_ACCOMPANY'].value_counts(dropna=False).to_dict())
    print('  동반자 수:', t['traveller']['TRAVEL_COMPANIONS_NUM'].value_counts(dropna=False).sort_index().head(8).to_dict())

    print('\n== 동반자 관계 (여행 수 기준)')
    rel = t['companion'].drop_duplicates(['TRAVEL_ID', 'REL_CD'])['REL_CD'].value_counts()
    print({f'{k} {rel_names.get(k, "?")}': n for k, n in rel.items()})

    print('\n== 이동 수단 (첫째)')
    mv = m['MVMN_CD_1'].value_counts(dropna=False).head(10)
    print({f'{k} {mov_names.get(k, "?")}': n for k, n in mv.items()})

    print('\n== 방문 선택 이유')
    ren = codes(t['codeb'], 'REN')
    print({f'{k} {ren.get(k, "?")}': n for k, n in v['VISIT_CHC_REASON_CD'].value_counts().items()})

    print('\n== 하루 방문지 수 (집·숙소·역 제외)')
    places = v[~v['VISIT_AREA_TYPE_CD'].isin(['9', '21', '22', '23', '24'])]
    per_day = places.groupby(['TRAVEL_ID', 'VISIT_START_YMD']).size()
    print(per_day.value_counts().sort_index().head(12).to_dict())

    print('\n== 장소(집·숙소·역 제외)에서 위치 정보가 있는 비율')
    addr = places['ROAD_NM_ADDR'].fillna(places['LOTNO_ADDR'])
    print('  주소:', round(addr.notna().mean(), 3), ' 좌표:', round(places['X_COORD'].notna().mean(), 3))
    print('  주소 첫 단어:', addr.str.split().str[0].value_counts(dropna=False).head(8).to_dict())
    x = pd.to_numeric(places['X_COORD'], errors='coerce')
    y = pd.to_numeric(places['Y_COORD'], errors='coerce')
    in_seoul_box = x.between(126.76, 127.19) & y.between(37.41, 37.72)
    print('  서울 범위 좌표:', int(in_seoul_box.sum()), '/ 주소가 서울:', int(addr.str.startswith('서울').sum()))

    print('\n== 식당/카페(11) 이름에 카페 낱말이 든 비율')
    food = places[places['VISIT_AREA_TYPE_CD'] == '11']['VISIT_AREA_NM'].fillna('')
    cafe_words = r'카페|커피|cafe|coffee|스타벅스|투썸|이디야|빽다방|메가|컴포즈|할리스|폴바셋|블루보틀|커피빈|탐앤탐스|파스쿠찌|엔제리너스|디저트|베이커리|제과|빵|도넛|케이크|와플|빙수|젤라또|아이스크림|찻집|다방|로스터'
    is_cafe = food.str.contains(cafe_words, case=False, regex=True)
    print('  카페로 보이는 곳:', int(is_cafe.sum()), '/', len(food))

    print('\n== 취식 활동 상세(20번 넘게 나온 값만)')
    act = t['activity']
    eat = act[act['ACTIVITY_TYPE_CD'] == '1']['ACTIVITY_DTL'].value_counts()
    print(eat[eat >= 20].head(20).to_dict())


if __name__ == '__main__':
    main()
