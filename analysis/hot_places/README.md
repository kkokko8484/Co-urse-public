# 홈 '요즘 뜨는 곳' 파일럿과 동네 영역

홈 '요즘 뜨는 곳'(docs/specs/home_hot_places.md)의 기준을 정할 때 돌려 본 스크립트. 서버 함수(`functions/hotplaces.js`)가
같은 규칙을 쓴다. 키는 `dart_defines.json`의 `KAKAO_REST_API_KEY`를 읽고 출력하지 않는다. 결과는 숫자만 저장한다.

| 파일 | 하는 일 |
|---|---|
| `export_hot_areas.py` | 서울 주요 121장소 영역(shp)에서 동네 10곳을 뽑아 `functions/hot_areas.json`을 만든다 (점 줄이기 포함) |
| `pilot.py` | 동네 영역 안 카카오 가게를 모으고 블로그 글을 센다 (1차) |
| `pilot2.py` | 1차에서 글 10개 이상인 곳을 다시 센다: 다른 뜻 이름, 비교 불가, 전국 매장 수 (2차) |
| `audit_sponsored.py` | 위 10곳 본문의 협찬 문구('제공받아·제공받았') 비율 |

```
analysis\.venv\Scripts\python -I analysis\hot_places\export_hot_areas.py "C:\Course Project\activity_data\raw\seoul_121\areas" functions\hot_areas.json
```
`pilot.py`·`pilot2.py`·`audit_sponsored.py`는 같은 폴더의 `out/`에 결과를 쓰고 읽는다 (`pilot.py --out`으로 정한다).

## 결과 (2026-11-24, 연남동·성수카페거리)

| | 연남동 | 성수 |
|---|---|---|
| 영역 안 가게·명소 | 698 | 471 |
| 최근 4주 글 10개 이상 | 166 | 143 |
| 체인·흔한 이름 / 다른 뜻 이름 / 한 주 몰림 / 비교 불가 | 13 / 36 / 11 / 5 | 15 / 2 / 14 / 9 |
| 뜨는 곳 / 꾸준한 인기 | 23 / 78 | 29 / 74 |
| 위 10곳 중 구글 확인 자동 통과 | 4 | 6 |

- 미리보기로 잡히는 협찬 표시는 1% 미만, 본문 검색으로는 위 10곳 글의 13% 이상.
- 검색어가 길면 카카오가 '원고료·체험단·협찬' 같은 낱말을 무시한다 (거의 모든 글이 걸림).
- 구글 평점은 거의 다 4.2~5.0 → 리뷰 수만 본다. 빨리 뜨는 곳일수록 구글 리뷰가 적어서 사람 확인으로 간다.
- 관광공사 운전자 음식점 순위(10월): 마포구 체인 뺀 12곳 중 연남동 영역 안 1곳, 성동구 13곳 중 성수 영역 안 4곳.
