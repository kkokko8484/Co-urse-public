# 개인정보 보호 (2026-12-08 보안 점검)

계기: 피드백(12/3) "이메일 등 식별 정보 암호화, 가입 시 개인정보 활용 동의, 주기적 고지". 점검 보고서는 `reports/보안 점검 2026-12-08.md`.

## 1. 모임은 초대 코드를 아는 사람만

- `group_sessions`: id로 읽기(get)만 로그인한 사람에게. **목록(list)은 막는다.** 예전에는 로그인(익명 포함)만 하면 모든 모임 목록과 초대 코드가 보였고, 아무 모임에나 참여 기록을 만들어 친구들의 알레르기(`private/consensus`, `group_preferences`)를 읽을 수 있었다.
- `invite_codes/{코드}` = `{sessionId, hostId, createdAt}`. 방장이 모임을 만들 때 같은 트랜잭션에서 만든다. id로 읽기만, 목록·고치기 없음. 모임이 지워지면 서버(`forgetGroupSession`)가 지운다.
- `group_members` 만들기: 참여 기록의 `inviteCode`가 모임 문서의 초대 코드와 같아야 한다 (방장도 같이 적는다). 고칠 때 `sessionId`·`userId`·`inviteCode`는 바꾸지 못한다.
- 앱(`group_service.dart`): 초대 코드 문서 → 모임 문서. 예전 규칙이 살아 있는 서버(초대 코드 문서를 못 읽거나 못 만듦)에서는 예전 방식(목록 검색)으로 한 번 더 해 본다 → 웹·앱을 규칙보다 먼저 올려도 된다.
- **규칙을 올리면 예전 앱(12/08 전 APK)은 모임을 만들거나 들어가지 못한다.** 규칙을 올리기 전에 기존 모임의 초대 코드 문서를 채운다(아래 5절).

## 2. 동의

- `users/{uid}.consent = {version, agreedAt, noticedAt, health, healthAt}`. 회원·모임 게스트(익명) 모두 같은 자리.
- 필수(개인정보 수집·이용) + 선택(건강 정보: 못 먹는 음식·알레르기·그 밖에 못 먹는 음식). 건강 정보는 민감정보로 볼 수 있어 따로 받는다.
- 회원: 가입 마무리 첫 단계(`ConsentScreen`). 예전 회원은 다음 로그인 때. 거부하면 로그아웃.
- 게스트: 모임 설문을 열 때. 거부하면 설문을 닫는다.
- 건강 정보에 동의하지 않으면 그 질문 대신 `HealthConsentCard`([동의하고 입력하기]), 저장 값은 비운다.
- 마이페이지 > 개인정보(`PrivacySettingsScreen`): 동의한 날, 건강 정보 켜고 끄기(끄면 내 취향·모임 응답의 건강 정보를 지운다), 처리방침.
- **규칙이 다시 확인**: `users` 문서와 `group_preferences`에 건강 정보가 있으면 `consent.health == true`여야 쓸 수 있다. 그래서 동의를 거둘 때는 지우고 나서 적는다 (`ConsentService`).
- 문구를 바꾸면 `ConsentService.currentVersion`을 올린다 → 모두 다시 동의.

## 3. 주기 고지

동의(또는 지난 고지)에서 1년이 지나면 앱을 열 때 한 번 안내(`showConsentNotice`)하고 `noticedAt`을 적는다.

## 4. 이메일

회원 문서에 저장하지 않는다 (Firebase 인증에만). 예전 문서의 `email`은 가입 상태를 읽을 때 지운다. 카카오 로그인 함수는 이메일을 돌려주지 않는다. Firestore는 저장 시 AES-256, 전송 시 TLS로 암호화된다.

## 5. 지우기 (서버 함수, `functions/privacy.js`)

| 함수 | 언제 | 지우는 것 |
|---|---|---|
| `forgetGroupMember` | 참여 기록이 지워질 때(나가기·탈퇴) | 그 모임 설문 응답, 계산 재료의 그 사람 취향, 후보의 그 사람 만족도·이유·음식 표시 (확정된 모임이면 먼저 코스 명단을 채움, 아래) |
| `forgetGroupSession` | 모임이 지워질 때 | 계산 재료, 초대 코드 문서, 모든 참여 기록·설문 응답 (확정된 모임이면 지우기 전에 코스 명단을 채움, 아래) |
| `forgetAccount` | 로그인 계정이 지워질 때(탈퇴) | 카카오 연결 기록, 남은 참여 기록·응답·푸시 주소·회원 문서 |
| `privacyRetentionDaily` | 매일 04:30 | 약속 날짜 + 30일 지난 모임의 설문 응답·계산 재료·초대 코드·수정 요청, 후보의 사람별 몫 (모임 문서·참여 기록은 확정 코스를 보려고 남김) |

짧은 링크(`shared_courses`)는 `expireAt` TTL 정책으로 지운다 (콘솔 설정).

**확정 코스를 읽는 사람 명단 (2026-12-09).** 확정 코스(`courses`, 주인은 방장)는 전에 주인과 그 모임 참여 기록이 있는 사람만 읽었다. 그래서 방장이 아닌 사람이 확정된 모임에서 나가거나 방장이 모임을 지우면(`forgetGroupSession`이 참여 기록을 모두 지움) 일정만 남고 코스를 못 읽어서, 일정 탭에 이름이 '저장된 코스'인 빈 일정이 생겼다. 이제는 이렇게 한다.
- 확정할 때 `memberIds`(확정 때 참여자 uid)를 함께 적는다 (`group_service.dart _confirm`).
- 규칙은 `memberIds`에 있는 사람도 코스와 장소를 읽게 한다 (`canReadCourse`). 명단은 주인만 바꾼다.
- `forgetGroupMember`·`forgetGroupSession`은 참여 기록이 없어지기 전후로 `participants`에서 명단을 채운다.
- 일정 목록은 코스와 장소를 다 읽은 일정만 보여 준다 (`FirestoreService.sortOutSchedules`). 이름이 '저장된 코스'인 빈 카드는 더 나오지 않는다. 연결 문제로 잠깐 못 읽으면 전에 읽어 둔 것을 보여 주고 2·5·15초 뒤 다시 읽는다.
- 코스를 볼 수 없거나 장소가 없는 일정을 만나면 앱이 `repairSchedules`를 한 번 부른다. 서버는 부른 사람의 일정만 보고 이렇게 한다 (`privacy.js scheduleRepairPlan`).
  - 확정 때 참여자였던 남의 모임 코스: 명단을 채워 되살린다. 설문 답이 담긴 코스('내 일정만' 고쳐 만든 복사 코스, `dietaryRestrictions` 같은 칸이 있음)는 누구 것이든 열지 않는다 (`PERSONAL_COURSE_FIELDS`).
  - 다시 볼 수 없는 일정은 지운다: 코스 id가 없음, 코스가 없음, 볼 수 있는 사람이 아님(주인·명단·지금 참여자 모두 아님), 장소가 하나도 없음. 장소가 없는지는 서버가 다시 세고, 만든 지 10분 안 된 코스는 건드리지 않는다. 그 일정만 쓰던 내 혼자 빈 코스도 지운다.
- 빈 코스는 저장하지 않는다: `saveCourse`는 장소가 없는 코스를 거절하고, 모임 확정도 장소가 없는 후보는 확정하지 않는다 (의견 합치기 결과가 비면 처음 코스로 정한다).

## 6. 배포 순서

1. 기존 모임의 `invite_codes` 채우기 (한 번, 서버 권한으로)
2. `firebase deploy --only firestore:rules,functions`
3. 웹 배포, 새 APK를 시연 폰에 설치 (예전 APK는 모임 만들기·참여가 막힌다)
4. `shared_courses.expireAt` TTL 켜기

## 시험

- 규칙: `tool/rules_test/` (12/08 기준 114개)
- 앱: `test/consent_test.dart`, 함수: `functions/privacy.test.js`
