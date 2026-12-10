# 모임 페르소나 시험 도구 (2026-11-26)

'친구들과 함께 코스 만들기'를 2~6명 페르소나 모임으로 여러 번 돌려 보는 도구. 결과 보고서는 `reports/모임 기능 페르소나 테스트 2026-11-26.md`.

## 1. 추천 엔진 (진짜 API·AI)
페르소나 15명으로 짠 모임 16개(`scenarios.json`)를 브라우저에서 `GroupRecommendService.buildCandidates`로 돌린다. Firestore에는 쓰지 않는다.
카카오·Google·TMAP·Gemini를 실제로 부르니 한 번 돌릴 때마다 요금·무료 한도를 쓴다 (16개에 약 5분).

1. 시나리오를 고쳤으면: `python -I -X utf8 tool/group_sim/make_scenarios.py` → `scenarios.json`
2. 빌드: `flutter build web --release -t tool/group_sim/group_sim_main.dart --dart-define-from-file=dart_defines.json -o build/group_sim_web`
3. 서버: `.claude/launch.json`의 `group-sim` (= `python -I tool/group_sim/server.py 8770 build/group_sim_web tool/group_sim build/group_sim_results`)
4. 브라우저로 `http://localhost:8770/?label=이름` (일부만: `&only=S01,S12`). 결과는 `build/group_sim_results/이름/S01.json …`
5. 판정: `python -I -X utf8 tool/group_sim/judge.py 이름 --detail`, 두 번 비교: `python -I -X utf8 tool/group_sim/compare.py run after`

결과 파일에는 엔진 실행 기록(`logs`)이 같이 남는다. `[모임 취향 합치기]`(AI에게 넘긴 모임 취향), `[모임 기획]`(AI가 정리한 모임·코스별 검색어),
`[모임 균형]`(덜 맞는 사람을 위해 바꾼 칸)을 보면 왜 그런 코스가 나왔는지 알 수 있다.

## 2. 투표·수정 요청 흐름 (요금 없음)
`flutter test test/group_flow_simulation_test.dart` — 앱이 쓰는 판단 함수(`GroupService.votingAction`·`votingResult`·`settleEditRound`·`mergeEdits`)에
페르소나(무난·보통·하나만·까다로움·늦음)가 1분 단위로 투표·요청·찬반하는 과정을 흘려 숫자를 찍는다.
