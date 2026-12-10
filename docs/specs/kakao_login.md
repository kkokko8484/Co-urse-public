# 카카오 로그인

Firebase는 구글·이메일과 달리 카카오 로그인을 직접 지원하지 않는다.
그래서 서버 함수가 카카오 토큰을 확인하고 Firebase 로그인 토큰(커스텀 토큰)을 만들어 준다.

## 흐름

1. 앱: 카카오톡이 있으면 카카오톡으로, 없거나 실패하면 카카오 계정(웹)으로 인증한다. (`AuthService.signInWithKakao`)
   - 사용자가 취소하면 아무 말 없이 로그인 화면에 그대로 둔다.
2. 앱 → 서버 함수 `kakaoLogin`(`functions/index.js`)에 카카오 액세스 토큰을 보낸다.
3. 서버: 카카오에 토큰을 확인한다. (`functions/kakao.js`)
   - `/v1/user/access_token_info`로 우리 앱(`KAKAO_APP_ID`)에서 받은 토큰인지 확인한다.
   - `/v2/user/me`로 회원번호·닉네임·프로필 사진·이메일(카카오가 인증한 것만)을 받는다.
4. 서버: 어느 Firebase 계정으로 로그인시킬지 고른다. (`kakao_accounts/{카카오 회원번호}`에 기억)
   - 전에 이 카카오 계정으로 로그인했으면 그 계정
   - 처음인데 모임에 게스트(익명)로 참여 중이면 그 게스트 계정을 회원으로 (모임 기록 유지, 구글·이메일 가입과 같다)
   - 둘 다 아니면 새 계정 `kakao:{회원번호}`
5. 서버 → 앱: 커스텀 토큰. 앱이 `signInWithCustomToken`으로 로그인하고, 처음이면 `users` 문서를 만든다.
   카카오 닉네임은 이름으로 쓰지 않는다. 실명과 취향은 이어지는 가입 마무리에서 받는다 (docs/specs/member_signup.md).

- 이메일은 Firebase 계정에 넣지 않고 `users` 문서에만 둔다. (같은 이메일로 이메일 가입한 계정이 있으면 오류가 나서)
- 같은 사람이 이메일 가입과 카카오 로그인을 둘 다 하면 다른 계정 두 개가 된다. (구글도 같다)
- 로그아웃하면 카카오 토큰도 지운다. 회원 탈퇴하면 카카오 앱 연결도 끊는다.
- `kakao_accounts`는 서버만 읽고 쓴다. 보안 규칙에 없어서 앱에서는 접근할 수 없다.

## 배포 (Firebase 프로젝트 권한이 있는 사람이 한 번)

1. 카카오 디벨로퍼스 > 내 애플리케이션 > 앱 설정 > 앱 > 일반에서 **앱 ID**(숫자)를 확인한다.
2. 카카오 디벨로퍼스 > 카카오 로그인이 **켜짐**인지, 동의항목에서 닉네임·프로필 사진(필요하면 이메일)을 켰는지 확인한다.
   플랫폼 > Android에 패키지명 `com.example.course_app`과 키 해시가 등록되어 있어야 한다.
3. 함수 배포 (Blaze 요금제 필요, 푸시 함수와 같이 올라간다):
   ```
   cd functions && npm install && cd ..
   firebase deploy --only functions
   ```
   `KAKAO_APP_ID`(앱 ID 1593441)는 `functions/.env.course-80961`에 들어 있어서 따로 묻지 않는다.
4. 커스텀 토큰을 만들 권한: Google Cloud 콘솔 > IAM에서 함수가 쓰는 서비스 계정
   (`743864649990-compute@developer.gserviceaccount.com`)에 **서비스 계정 토큰 생성자**
   (Service Account Token Creator) 역할을 준다. 안 주면 로그인 때 서버 로그에
   `iam.serviceAccounts.signBlob` 권한 오류가 난다. IAM Service Account Credentials API도 사용 설정되어 있어야 한다.

## 확인

- `cd functions && npm test` (토큰 확인, 계정 고르기)
- 폰에서: 로그아웃 상태로 카카오 로그인 → (처음이면 이름 → 취향 가입 마무리) → 로그인 화면이 닫히고 마이페이지에 실명이 보인다.
  모임에 게스트로 참여한 뒤 카카오 로그인 → 그 모임이 그대로 보인다.
