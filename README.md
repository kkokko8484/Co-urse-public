# Co:urse

**사용자 취향 분석 AI 약속 코스 추천 앱**

뭘 할지 정하지 못한 약속을 위해, 설문 답을 바탕으로 식사·카페·활동 코스를 짜 주는 Flutter 앱입니다.
AI가 코스를 기획하고, 실제 가게를 검색해 영업 여부·평점·최근 후기로 검증한 뒤, 믿고 갈 수 있는 곳만 추천합니다.

- 시연 영상: (추가 예정)

## 주요 기능

**상황에 맞는 코스 추천받기 (혼자)**
- 날짜·시간·만날 장소(현재 위치 가능)를 먼저 고르고, 코스 구성(식사·카페·활동)과 순서를 직접 정합니다.
- 누구와, 상황, 음식·분위기·활동 취향, 예산, 알레르기·못 먹는 음식, 피하고 싶은 것을 설문으로 받습니다. 저장해 둔 내 취향을 불러올 수도 있습니다.
- Gemini가 코스를 기획하면 카카오에서 실제 가게를 찾고, Google 영업 상태·영업시간·예산과 최근 블로그 글로 폐업하거나 문 닫은 곳을 거릅니다. 남은 후보 중 Gemini가 장소를 고르고 추천 이유를 씁니다.
- 2·3번 장소는 1번 장소 근처(걷는 거리 기준)에서 골라 동선이 이어집니다.
- 장소별 다시 추천, 문장으로 직접 찾기("조용하고 창가 자리 있는 카페")로 코스를 고칠 수 있습니다.

**친구들과 함께 코스 만들기 (모임)**
- 방장이 방을 만들고 초대 코드를 보내면, 친구는 회원가입 없이 닉네임만으로 참여해 설문과 메모를 남깁니다.
- 생일처럼 주인공이 있는 모임은 주인공을 지정할 수 있습니다.
- AI가 기준이 다른 세 코스를 만듭니다: **A 모두의 취향 / B 주인공(또는 상황) 맞춤 / C 요즘 인기**
- 투표로 코스를 확정하면 참여자 모두의 일정에 저장됩니다.

**장소 정보와 일정**
- Google 사진·평점·영업시간, 그리고 내 약속에 맞춘 **AI 후기 요약**(협찬·광고 글 제외, 두 명 이상이 공통으로 말한 내용만)을 보여 줍니다.
- 저장한 일정의 코스를 편집하고, TMAP 도보 길안내(전체 코스 경로 표시)로 장소 사이를 걸어갈 수 있습니다.
- 일정을 카카오맵·네이버 지도 링크와 함께 공유할 수 있습니다.

**그 밖에**
- 탐색 탭: 동네 장소를 검색하고 "여기서 코스 만들기"로 그 가게부터 시작하는 코스를 짭니다.
- 홈의 오늘의 추천, 모임 진행 알림, 이메일·Google·카카오 로그인, 마이페이지(내 취향 저장)

## 사용 기술

| 구분 | 기술 |
|---|---|
| 앱 | Flutter (Dart) |
| 디자인 | Figma |
| 로그인·데이터 | Firebase Authentication, Cloud Firestore (보안 규칙: `firestore.rules`) |
| AI | Gemini (Firebase AI Logic) |
| 장소 검색 | 카카오 Local API, 카카오 블로그 검색, 네이버 검색 API(보완) |
| 장소 검증 | Google Places API (New) |
| 지도·길안내 | TMAP 보행자 경로 API |

![주요 콘텐츠 구성](docs/exhibition/architecture.png)

## 실행 방법

이 앱은 외부 API 키가 있어야 장소 검색·지도·장소 정보가 동작합니다. 키는 저장소에 올리지 않습니다.

1. [Flutter SDK](https://docs.flutter.dev/get-started/install)를 설치합니다. (3.41에서 확인)
2. 의존성을 설치합니다.
   ```bash
   flutter pub get
   ```
3. `dart_defines.example.json`을 복사해 `dart_defines.json`을 만들고, 발급받은 키를 넣습니다.
   - `KAKAO_REST_API_KEY`, `KAKAO_NATIVE_APP_KEY`: [카카오 디벨로퍼스](https://developers.kakao.com)
   - `TMAP_APP_KEY`: [SK open API](https://openapi.sk.com)
   - `GOOGLE_PLACES_API_KEY`: Google Cloud에서 Places API (New)를 켜고 발급
   - (선택) `NAVER_CLIENT_ID`, `NAVER_CLIENT_SECRET`: 카카오 검색 결과가 없을 때만 씁니다.
4. 실행합니다.
   ```bash
   flutter run --dart-define-from-file=dart_defines.json
   ```

키가 없으면 해당 기능만 빈 결과를 돌려주고 앱은 실행됩니다. 자세한 내용은 `API_SETUP.md`를 참고해 주세요.

## 폴더 구조

```
lib/
  main.dart        앱 진입점 (스플래시 → 홈)
  app_colors.dart  색·글자·모서리 디자인 기준
  config/          API 키 읽기 (dart-define)
  models/          데이터 모델 (코스, 모임, 취향)
  data/            설문 선택지
  services/        AI 코스 기획·선택, 장소 검색·검증, 후기 요약, 모임, Firestore
  screens/         화면
  widgets/         공용 위젯
docs/specs/        추천 규칙·거리 기준·모임 추천 설계 문서
test/              단위 테스트
```
