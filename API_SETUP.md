# API 키 설정

키는 저장소에 올리지 않습니다. 앱 키는 `dart_defines.json`(`.gitignore`에 들어 있음)에, 서버 키는 Google Secret Manager에 둡니다.

## 앱 (`dart_defines.json`)

`dart_defines.example.json`을 복사해 `dart_defines.json`을 만들고 값을 채운 뒤 실행합니다.

```bash
flutter run --dart-define-from-file=dart_defines.json
```

| 키 | 쓰는 곳 | 발급 |
|---|---|---|
| `KAKAO_REST_API_KEY` | 장소·블로그 검색, 주차장 찾기, 자동차 길찾기 (코스 추천에 꼭 필요) | [카카오 디벨로퍼스](https://developers.kakao.com) |
| `KAKAO_NATIVE_APP_KEY` | 카카오 로그인·카카오톡 공유 (안드로이드) | 카카오 디벨로퍼스 |
| `KAKAO_JS_APP_KEY` | 카카오 로그인·카카오톡 공유 (웹) | 카카오 디벨로퍼스 |
| `TMAP_APP_KEY` | 도보 경로·길안내 | [SK open API](https://openapi.sk.com) |
| `GEMINI_API_KEY` | (선택) Gemini API를 직접 부를 때. 없으면 Firebase AI Logic을 씁니다. | [Google AI Studio](https://aistudio.google.com) |
| `NAVER_CLIENT_ID`, `NAVER_CLIENT_SECRET` | (선택) 카카오 검색 결과가 없을 때만 씁니다. | [네이버 개발자센터](https://developers.naver.com) |
| `GOOGLE_PLACES_API_KEY` | (선택) 장소 정보 보완 | Google Cloud에서 Places API (New) 사용 설정 |

- 키가 없으면 그 기능만 빈 결과를 돌려주고 앱은 실행됩니다.
- 안드로이드 카카오 로그인을 직접 만든 키로 쓰려면 `android/app/src/main/AndroidManifest.xml`의 `kakao<네이티브 앱 키>` 스킴 두 곳도 같은 키로 바꿔야 합니다.

### 빌드 설정 (선택)

바꿀 때만 넣습니다. 빈 값으로 넣으면 기본값 대신 빈 값이 쓰입니다.

| 이름 | 기본값 | 내용 |
|---|---|---|
| `GEMINI_MODEL` | `gemini-3.1-flash-lite` | 코스 기획·선택에 쓰는 모델 |
| `GEMINI_FREE_MODEL` | `gemini-3.5-flash-lite` | `GEMINI_API_KEY`로 물을 때 쓰는 모델 |
| `GEMINI_FREE_FIRST` | `false` | `true`면 `GEMINI_API_KEY`를 먼저 씁니다. |
| `GEMINI_BACKEND` | Gemini Developer API | `agent`면 Agent Platform(구 Vertex AI)을 씁니다. |

## 서버 함수 (`functions/`)

비밀 값은 Secret Manager에 넣습니다.

```bash
firebase functions:secrets:set 이름
```

| 이름 | 쓰는 곳 |
|---|---|
| `KAKAO_REST_API_KEY` | 웹 카카오 로그인, 홈 '요즘 뜨는 곳'의 장소·블로그 검색 |
| `KAKAO_CLIENT_SECRET` | 웹 카카오 로그인 |
| `SEOUL_SUBWAY_KEY` | 서울 지하철 실시간 도착 (서울 열린데이터광장) |
| `BUS_API_KEY` | 서울 버스 도착 정보 (공공데이터포털) |
| `TAGO_API_KEY` | 서울 밖 버스 도착 정보 (국토교통부 TAGO) |
| `SEOUL_API_KEY`, `TOUR_API_KEY` | 근처 문화행사 (서울시, 한국관광공사 TourAPI) |
| `GOOGLE_PLACES_API_KEY` | (선택) '요즘 뜨는 곳' 제보 장소 확인. `none`으로 두면 사람이 확인합니다. |

`functions/.env.course-80961`에는 비밀이 아닌 카카오 앱 ID만 들어 있습니다.
