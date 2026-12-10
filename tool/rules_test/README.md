# Firestore 보안 규칙 시험

앱이 실제로 하는 읽기·쓰기를 에뮬레이터에서 흉내 내서 `firestore.rules`를 시험한다.

- `rules_1124.test.cjs`: 11/24 버그 점검 H10 (12/08 초대 코드 방식에 맞게 고침)
- `rules_1207.test.cjs`: 짧은 링크·예약 담당
- `rules_1208.test.cjs`: 12/08 보안 점검 (모임 목록 막기, 초대 코드로만 참여, 건강 정보는 동의한 사람만)
- `rules_1209.test.cjs`: 확정 코스를 읽는 사람 명단 (`courses.memberIds`): 모임에서 나가거나 모임이 지워져도 일정의 코스를 본다

이 PC는 Java 17이라 firebase-tools 13을 따로 깐다 (설치한 CLI 15는 Java 21 필요).

```
npm i @firebase/rules-unit-testing@3.0.4 firebase@10.14.1 firebase-tools@13.35.1   # 이 폴더 밖 아무 데나
cp ../../firestore.rules .
NODE_PATH=./node_modules ./node_modules/.bin/firebase emulators:exec --only firestore --project demo-course "node rules_1208.test.cjs firestore.rules"
```
