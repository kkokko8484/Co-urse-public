# 홈 '요즘 뜨는 곳'

홈의 '이번 주 근처 행사' 자리 (2026-11-24 바꿈). 서울시가 정한 동네(주요 장소 영역)마다
**요즘 뜨는 곳**과 **많이 찾아가는 곳**을 보여 주고, 가게에서 바로 코스를 짤 수 있게 한다.
시안 캔버스: https://claude.ai/artifact/7DLZBXtjr6h5kJsKLsL7LG (A '사진 카드 그대로'로 결정)

- 왜 이렇게: 행사는 "다 별로"라 뺌. AI가 고르면 근거를 보여 줄 수 없어서, 숫자로 근거를 보여 줄 수 있는 데이터만 쓴다.
- 행사 서버 함수(`nearbyEventsDaily`)와 `lib/widgets/nearby_events_section.dart`는 아직 지우지 않았다 (홈에서만 뺌).

## 두 층

| | 요즘 뜨는 곳 | 많이 찾아가는 곳 |
|---|---|---|
| 데이터 | 카카오 블로그 글 수 (최근 4주 vs 그 전 8주) + 구글 리뷰 수 | 한국관광공사 '운전자 음식점 검색 순위' (T맵) |
| 잘 잡는 것 | 요즘 늘어나는 곳, 걸어서 가는 골목 가게 | 이미 크게 인기 있는 곳 (광고로 못 부풀림) |
| 약한 것 | 체험단·협찬 글이 섞인다 → 구글·사람 확인 | 구마다 10곳, 차로 가는 곳 위주, 달마다 한 번 |
| 갱신 | 서버가 매일 동네 1~2곳씩 돌아가며 | 매달 8일쯤 지난달 순위를 사람이 옮겨 적기 |

## 요즘 뜨는 곳 고르는 법 (서버 `functions/hotplaces.js`)

1. **동네**: 서울 실시간 도시데이터 '주요 121장소' 영역 중 핫플 동네 10곳 (`functions/hot_areas.json`).
   경계 바로 밖의 유명한 가게(성수족발)가 있어서 경계에서 100m까지 넣는다.
2. **가게 모으기**: 카카오 장소 검색(카페 CE7·음식점 FD6). 한 번에 45곳까지라 넘치면 4칸으로 나눈다.
3. **글 세기**: "가게 이름 + 구"를 카카오 블로그에서 최신순으로 찾아 제목·미리보기에 이름이 든 글만 센다
   (앱 `BlogActivityService`와 같은 규칙, 협찬 표시가 보이는 글은 `SponsoredPosts`로 뺀다).
4. **거르기**
   - 체인: 지점 표시를 뗀 이름이 전국 30곳 이상
   - 다른 뜻으로 쓰이는 이름('사무실에', '각별한'): 동네 이름이 같이 나온 글 30% 미만
   - 평소와 비교 불가: 카카오가 보여 주는 한도에서 끊겨 8주 전까지 못 간 곳
5. **뜨는 곳**: 최근 4주 10개 이상이고 평소(그 전 8주의 4주 평균)의 1.3배 이상이거나,
   새로 생긴 곳(이름이 든 첫 글이 8주 안)인데 줄고 있지 않은 곳(최근 4주 ≥ 그 전).
   순서 = 최근 4주 글 수 × 오른 배수(최대 3배). 20곳까지 저장한다.
6. **위 10곳 검증**
   - 구글 장소에서 같은 곳 찾기(100m 안 + 이름 비슷). 폐업이면 뺀다.
   - 구글 리뷰 30개 이상이고 최근 4주 블로그 글이 구글 리뷰 수보다 적으면 **자동 통과**(`review: auto`)
   - 아니면 **사람 확인**(`pending`): 구글 리뷰가 적음·구글에 없음·한 주에 60% 넘게 몰림·본문 협찬 문구 30% 이상 등
   - 팀원이 Firebase 콘솔에서 `review`를 `approved`/`rejected`로 바꾸면 다음 집계에도 그대로 둔다.
7. **앱은 `auto`·`approved`만** 보여 준다.

### 파일럿에서 알게 된 것 (2026-11-24, 연남·성수)
- 미리보기로 잡히는 협찬 표시는 1% 미만. 본문 검색('이름 + 구 + 제공받아/제공받았')으로는 위 10곳 글의 13% 이상.
  '원고료·체험단·협찬' 같은 낱말은 검색어가 길면 카카오가 무시해서 거의 모든 글이 걸린다 → 쓰지 않는다.
- 구글 평점은 거의 다 4.2~5.0이라 거르는 힘이 없다 → 리뷰 수만 본다.
- 빨리 뜨는 곳일수록 구글 리뷰가 아직 적어서 사람 확인으로 간다. 사람 확인을 빼면 '원래 인기 있는 곳' 목록이 된다.
- 위 10곳 자동 통과: 연남 4곳 / 성수 6곳.

## 많이 찾아가는 곳 (T맵)

- 출처: 대한민국 구석구석 '운전자 음식점 검색 순위' (https://korean.visitkorea.or.kr/main/area_chart.do).
  T맵에서 목적지로 찾고 실제로 1분·100m 이상 운전해 간 횟수. 구마다 현지인·외지인 TOP 10, 매달 8일쯤 지난달.
- **공식 API가 없다** (페이지가 사이트 내부 호출로 그린다) → 자동으로 긁지 않고, 매달 사람이 `functions/hot_places_tmap.json`에 옮겨 적고 배포한다.
- 체인(맥도날드 DT·애슐리퀸즈 등)은 뺀다. 그대로 쓰면 서울 1위가 맥도날드 DT였다 (2026-09 보도).
- 동네 영역 안 가게만 남긴다. 10월 기준 성동구 → 성수 4곳, 마포구 → 연남동 1곳.

## 저장 모양 (`hot_places/{동네 코드}`)

`{code, name, short, gu, center{lat,lng}, baseDate, updatedAt, scanned, candidates, funnel, rising[], popular[], popularMonth, popularSource}`
- rising 항목: `kakaoId, name, category, group, address, roadAddress, phone, placeUrl, lat, lng, recent, prior, ratio, isNew,
  weekly[12], burst, strictShare, sponsoredShare, branches, googlePlaceId, review, reasons[]`
- popular 항목: `name, kakaoId, category, address, roadAddress, placeUrl, lat, lng, localRank, visitorRank`
- **구글 약관**: 장소 id만 저장한다. 평점·리뷰 수·사진은 저장하지 않고 앱이 볼 때 가져온다 (`HotPlaceGoogle`).
- `hot_place_reports`: '정보가 달라요' 신고 (`areaCode, kakaoId, uid, createdAt`). 서버 함수 `hotPlaceReported`가
  30일 안 2건이면 그 가게를 `pending`으로 돌린다. 앱에서는 남기기만 하고 읽지 않는다.

## 앱

- `lib/services/hot_place_service.dart`: 동네 문서 모두 읽기(하루 한 번), 동네 순서, 도보 시간.
  - 칩 순서: 기준 위치에서 가장 가까운 동네(핀)가 맨 앞, 나머지는 보여 줄 뜨는 곳이 많은 순. 보여 줄 게 없는 동네는 뺀다.
  - 도보 시간은 2km 안일 때만 (앱 공통 `CourseApiService.walkMinutesFor`), 멀면 동네 이름.
- `lib/widgets/hot_places_section.dart`: 시안 A. 제목·설명 → 동네 칩 → 200×248 사진 카드(구글 사진, 없으면 업종 그림)
  → 많이 찾아가는 곳 회색 상자 → 출처 세 줄.
- `lib/widgets/hot_place_sheet.dart`: '왜 뜨는 곳인가요?' (글 수·주별 그래프·확인한 것·구글 리뷰는 볼 때 가져옴)
  / [정보가 달라요] [이 장소로 코스 짜기]. [내가 바로 정하기]면 이 가게를 1번 장소·만나는 곳으로, [모임 만들어 같이 정하기]면 만나는 곳으로 시작한다.
- 출처 표시: '카카오 블로그 · Google 지도', '동네 영역: 서울특별시 공공데이터', '많이 찾아가는 곳: 한국관광공사 데이터랩 (T맵)'.

## 서버가 도는 방식 (`functions/index.js`)

- `hotPlacesDaily`: 매일 04:00. `_meta`를 보고 오래전에 센 동네부터 **하루 2곳까지** (300초가 지나면 새 동네를 시작하지 않는다).
  동네 10곳이면 5일마다 한 번씩 새로 센다. 동네 하나 끝날 때마다 `_meta`를 남겨서 끊겨도 다음 날 이어 간다.
- 동네 하나(가게 500곳 안팎)에 카카오 요청 약 1,300~2,000번, 구글 Text Search 최대 10번(위 10곳).
  하루 2곳이면 구글은 한 달 약 600번. 평점·리뷰 수 필드라 요금 등급이 높으니 콘솔에서 무료 한도를 확인한다.
- 카카오 키가 거절되면 그날은 멈춘다. 구글 키가 거절되면 구글 확인만 건너뛰고 모두 사람 확인으로 보낸다.
- `hotPlaceReported`: 신고가 들어오면 그 가게의 30일 안 신고(한 사람 한 건)를 세서 2건이면 `pending`으로.
  팀원이 거절(rejected)한 곳은 건드리지 않는다. 집계 중에 2번째 신고가 오면 집계 결과가 덮을 수 있다 (다음 집계에 바로잡힘).
- 영어 이름만 있는 구글 장소는 맞추지 못해 '구글에 없어요'로 사람 확인에 간다.
- 동네 영역 파일은 `analysis/hot_places/export_hot_areas.py`로 다시 만든다.

## 설정과 배포 (처음 한 번)

1. 키를 Secret Manager에 넣기 (저장소에는 넣지 않는다)
   ```
   firebase functions:secrets:set KAKAO_REST_API_KEY
   firebase functions:secrets:set GOOGLE_PLACES_API_KEY
   ```
2. `firebase deploy --only firestore:rules,functions:hotPlacesDaily,functions:hotPlaceReported`
3. 첫 데이터: Cloud Scheduler에서 hotPlacesDaily를 강제 실행 (한 번에 동네 1~2곳, 10곳이 다 차려면 며칠).

## 확인

- `cd functions && npm test`
- `flutter test test/hot_place_service_test.dart`
- 매주: Firestore `hot_places/*`에서 `review: pending`인 가게를 열어 블로그 글 몇 개·구글 리뷰를 보고 approved/rejected로 바꾼다.
- 매달 8일쯤: 맛집차트에서 동네가 있는 구(성동·마포·종로·용산·송파·강남)의 현지인·외지인 순위를 `hot_places_tmap.json`에 옮겨 적고 배포.
