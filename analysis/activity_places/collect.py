"""활동 장소 분석용: 키가 필요한 공공 API를 받아 JSON으로 저장한다.

- 서울 열린데이터광장 (서울 키): 문화공간 정보, 대규모점포 인허가, 지하철 역사 위치
- 한국관광공사 TourAPI (공공데이터포털 키): 서울 관광지·문화시설·레포츠·쇼핑

키는 환경변수(SEOUL_API_KEY, DATA_GO_KR_KEY)에서 읽고, 없으면 물어본다. 키는 화면·파일·로그에 남기지 않는다.

    analysis/.venv/Scripts/python -I analysis/activity_places/collect.py --out "C:/Course Project/activity_data/raw"
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

SEOUL_SERVICES = {
    'culturalSpaceInfo': 'cultural_spaces',     # 서울시 문화공간 정보
    'LOCALDATA_082501': 'large_stores',         # 서울시 대규모점포 인허가 정보
    'subwayStationMaster': 'subway_stations',   # 서울시 역사마스터 정보
}
TOUR_TYPES = {'12': '관광지', '14': '문화시설', '28': '레포츠', '38': '쇼핑'}
TOUR_URL = 'https://apis.data.go.kr/B551011/KorService2/areaBasedList2'


def ask_key(env_name: str, label: str) -> str:
    key = os.environ.get(env_name, '').strip()
    if not key:
        key = input(f'{label}를 붙여 넣고 Enter (화면에서 바로 지워져요): ').strip()
        os.system('cls' if os.name == 'nt' else 'clear')
        sys.stdout.write('\033[3J\033[2J\033[H')  # 스크롤 기록까지 지우기
        sys.stdout.flush()
    return key


def get_json(url: str, retries: int = 3):
    last = None
    for attempt in range(retries):
        try:
            with urllib.request.urlopen(url, timeout=60) as resp:
                # 서울 문화공간 소개글(HTML)에 줄바꿈 같은 제어 문자가 그대로 들어 있어 strict=False로 읽는다
                return json.loads(resp.read().decode('utf-8'), strict=False)
        except urllib.error.HTTPError as e:  # 키가 든 주소는 출력하지 않는다
            last = f'HTTP {e.code}'
        except Exception as e:
            last = type(e).__name__
        time.sleep(1 + attempt)
    raise RuntimeError(f'요청 실패 ({last})')


def keys_from_firebase(repo: Path) -> dict:
    """Secret Manager에 넣어 둔 키를 firebase CLI로 꺼낸다 (화면에 출력하지 않는다)."""
    exe = shutil.which('firebase.cmd') or shutil.which('firebase')
    keys = {}
    for env_name, secret in (('SEOUL_API_KEY', 'SEOUL_API_KEY'), ('DATA_GO_KR_KEY', 'TOUR_API_KEY')):
        try:
            out = subprocess.run([exe, 'functions:secrets:access', secret], cwd=repo, capture_output=True,
                                 text=True, timeout=120)
            value = out.stdout.strip().splitlines()[-1].strip() if out.returncode == 0 and out.stdout.strip() else ''
        except Exception:
            value = ''
        keys[env_name] = value
        print(f'{secret}: {"가져옴" if value else "못 가져옴"}')
    return keys


def collect_seoul(key: str, out: Path, summary: dict):
    quoted = urllib.parse.quote(key, safe='')
    for service, name in SEOUL_SERVICES.items():
        rows, start, total = [], 1, None
        while total is None or start <= total:
            end = start + 999
            data = get_json(f'http://openapi.seoul.go.kr:8088/{quoted}/json/{service}/{start}/{end}/')
            body = data.get(service)
            if not body:
                summary[name] = f"실패: {data.get('RESULT', {}).get('MESSAGE', '응답 없음')}"
                break
            total = int(body['list_total_count'])
            rows += body.get('row', [])
            start = end + 1
        else:
            (out / f'{name}.json').write_text(json.dumps(rows, ensure_ascii=False), encoding='utf-8')
            summary[name] = len(rows)
        print(f'서울 {name}: {summary[name]}')


def collect_tour(key: str, out: Path, summary: dict):
    service_key = key if '%' in key else urllib.parse.quote(key, safe='')  # functions/events.js와 같은 규칙
    for ctype, label in TOUR_TYPES.items():
        items, page, total = [], 1, None
        while total is None or (page - 1) * 500 < total:
            query = urllib.parse.urlencode({
                'MobileOS': 'ETC', 'MobileApp': 'Course', '_type': 'json', 'numOfRows': 500, 'pageNo': page,
                'arrange': 'A', 'contentTypeId': ctype, 'lDongRegnCd': '11',
            })
            data = get_json(f'{TOUR_URL}?serviceKey={service_key}&{query}')
            header = data.get('response', {}).get('header', {})
            if header.get('resultCode') not in ('0000', '00'):
                summary[f'tour_{ctype}'] = f"실패: {header.get('resultCode')} {header.get('resultMsg')}"[:120]
                break
            body = data['response']['body']
            total = int(body.get('totalCount') or 0)
            got = (body.get('items') or {}).get('item') or []
            items += got if isinstance(got, list) else [got]
            page += 1
            if not got:
                break
        else:
            pass
        if not str(summary.get(f'tour_{ctype}', '')).startswith('실패'):
            (out / f'tour_{ctype}.json').write_text(json.dumps(items, ensure_ascii=False), encoding='utf-8')
            summary[f'tour_{ctype}'] = len(items)
        print(f'관광공사 {label}: {summary[f"tour_{ctype}"]}')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--keys-from-firebase', action='store_true',
                        help='Secret Manager의 SEOUL_API_KEY·TOUR_API_KEY를 firebase CLI로 꺼내 쓴다')
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')

    seoul_out = args.out / 'seoul_api'
    tour_out = args.out / 'tourapi'
    seoul_out.mkdir(parents=True, exist_ok=True)
    tour_out.mkdir(parents=True, exist_ok=True)

    if args.keys_from_firebase:
        keys = keys_from_firebase(Path(__file__).resolve().parents[2])  # 저장소 루트 (.firebaserc)
        seoul_key, tour_key = keys['SEOUL_API_KEY'], keys['DATA_GO_KR_KEY']
    else:
        seoul_key = ask_key('SEOUL_API_KEY', '서울 열린데이터광장 인증키')
        tour_key = ask_key('DATA_GO_KR_KEY', '공공데이터포털 인증키')
    print('키를 받았어요. 모으는 중…')

    summary = {}
    for step, fn, key, out in (('서울', collect_seoul, seoul_key, seoul_out), ('관광공사', collect_tour, tour_key, tour_out)):
        if not key:
            summary[step] = '키 없음'
            continue
        try:
            fn(key, out, summary)
        except Exception as e:
            summary[step] = f'실패: {e}'
            print(f'{step}: 실패 {e}')

    (args.out / 'collect_summary.json').write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding='utf-8')
    print('끝났어요. 이 창은 닫아도 돼요.')


if __name__ == '__main__':
    main()
