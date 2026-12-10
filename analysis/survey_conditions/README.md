# 설문 칸별 조건 실측 (2026-12-03)

설문 '분위기'를 칸별 조건(콘센트·카공·단체석·룸·주차·화장실 등)으로 바꾸기 전에,
블로그 후기와 Google Atmosphere 항목에 그 정보가 얼마나 있는지 잰 스크립트.
결과와 해석은 `reports/설문 바꾸기 회의 분석 2026-12-03.md` 8장.

## 돌리는 순서

저장소 루트에서 `node analysis/survey_conditions/scripts/<이름>`으로 돌린다. 키는 `dart_defines.json`에서 읽는다. `<out>`은 저장소 밖 폴더.

| 순서 | 스크립트와 인자 | 하는 일 | 호출 |
|---|---|---|---|
| 1 | `sample.mjs dart_defines.json lib/services/chain_store.dart <out>/sample.json` | 역 8곳 1km 안 카페·식당 5곳씩 (카카오 정확도순, 체인·다른 업종 빼고) | 카카오 키워드 검색 |
| 2 | `blog.mjs dart_defines.json <out>/sample.json <out>/blog.json` | 가게마다 "이름 + 구 + 조건 말" 블로그 검색(정확도순 10개)과 기준 검색(최신순 50개) | 카카오 블로그 약 840번 |
| 3 | `google.mjs dart_defines.json <out>/sample.json <out>/google.json` | Google에서 같은 가게 찾기(IDs only, 무료) → Atmosphere 항목 상세 조회 | Google 상세 약 85번, 약 $2 |
| 4 | `parking.mjs dart_defines.json <out>/sample.json <out>/parking.json` | 가게 300m 안 주차장 (업종 PK6) | 카카오 80번 |
| 5 | `summarize.mjs <out>/blog.json <out>/google.json analysis/survey_conditions/summary_2026-12-03.json` | 느슨·엄격 기준 비율, 네이버 '편의시설' 줄, Google 항목, 블로그↔Google 비교 | 없음 |
| 6 | `label.mjs dart_defines.json <out>/sample.json <out>/blog.json <종류> <조건> [개수]` | 엄격 기준 글을 다시 찾아 조건 말 앞뒤를 화면에만 보여 줌 (사람이 읽고 맞는지 매김) | 카카오 블로그 |

- `conditions.mjs`: 조건마다 검색어와 '언급 / 된다 / 안 된다' 표현. 12/03에 글을 직접 읽고 놓친 표현을 고쳤다.
- `common.mjs`: 키 읽기, 카카오 호출, 앱과 같은 가게 이름 다듬기(`coreName`), 체인 판단(`chain_store.dart`를 읽음).
- 엄격 기준: 제목에 가게 이름이 있고 'N곳 모음'·일상·일기 글이 아닌 글. 느슨 기준(지금 앱 방식)은 글 어디든 가게 이름이 있으면 된다.

## 저장하는 것

- `summary_2026-12-03.json`: 숫자만 (조건별 가게 수, Google 항목별 값 수, 블로그↔Google 비교).
- `<out>`의 원본(블로그 미리보기, Google 응답)은 남의 글이고 Google 약관도 있어서 저장소에 넣지 않는다. 다시 돌리면 다시 만들어진다 (검색 결과는 날마다 조금씩 달라진다).
