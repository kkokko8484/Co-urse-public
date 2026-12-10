/**
 * 카카오 로그인 → Firebase 로그인 (docs/specs/kakao_login.md)
 * Firebase는 카카오 로그인을 직접 지원하지 않아서, 앱이 받은 카카오 토큰을 서버가 카카오에 확인하고
 * 그 사람의 Firebase 로그인 토큰(커스텀 토큰)을 만들어 준다. 여기는 그중 서버 밖과 상관없는 부분만.
 */
const KAKAO_API = 'https://kapi.kakao.com';

async function getKakao(path, accessToken, fetchFn) {
  const res = await fetchFn(KAKAO_API + path, {
    headers: {Authorization: `Bearer ${accessToken}`},
  });
  if (!res.ok) {
    const err = new Error(`카카오 ${path} 응답 ${res.status}`);
    err.status = res.status;
    throw err;
  }
  return res.json();
}

/**
 * 카카오 토큰이 진짜이고 우리 앱(expectedAppId)에서 받은 것인지 확인하고 그 사람 정보를 돌려준다.
 * 이메일은 카카오가 인증했다고 한 것만 쓴다.
 */
async function verifyKakaoToken(accessToken, expectedAppId, fetchFn = fetch) {
  if (!expectedAppId) throw new Error('KAKAO_APP_ID가 설정되지 않았습니다.');

  const info = await getKakao('/v1/user/access_token_info', accessToken, fetchFn);
  if (String(info.app_id) !== String(expectedAppId)) {
    throw new Error(`다른 앱의 카카오 토큰입니다. (app_id ${info.app_id})`);
  }

  const me = await getKakao('/v2/user/me', accessToken, fetchFn);
  if (me.id == null || String(me.id) !== String(info.id)) {
    throw new Error('카카오 사용자 정보가 토큰과 맞지 않습니다.');
  }

  const account = me.kakao_account || {};
  const profile = account.profile || {};
  return {
    kakaoId: String(me.id),
    nickname: profile.nickname || null,
    email: account.email && account.is_email_verified ? account.email : null,
    profileImage: profile.profile_image_url || null,
  };
}

/**
 * 어느 Firebase 계정(uid)으로 로그인시킬지.
 * - 이 카카오 계정으로 전에 로그인한 적이 있으면 그 계정.
 * - 처음인데 모임에 게스트(익명)로 참여 중이면 그 게스트 계정을 그대로 회원으로 (모임 기록 유지).
 * - 둘 다 아니면 새 계정 "kakao:{카카오 회원번호}".
 */
function chooseUid({mappedUid, callerUid, callerProvider, kakaoId}) {
  if (mappedUid) return mappedUid;
  if (callerUid && callerProvider === 'anonymous') return callerUid;
  return `kakao:${kakaoId}`;
}

/**
 * 웹 카카오 로그인: 카카오 로그인 창이 준 인가 코드를 카카오 토큰(access token)으로 바꾼다.
 * client_id는 REST 키, redirect_uri는 인가 코드를 받을 때 쓴 주소와 같아야 한다.
 * 클라이언트 시크릿은 12/07 기준 켜져 있다 (Secret Manager KAKAO_CLIENT_SECRET).
 */
async function exchangeKakaoCode({code, redirectUri, restApiKey, clientSecret}, fetchFn = fetch) {
  if (!restApiKey) throw new Error('KAKAO_REST_API_KEY가 설정되지 않았습니다.');
  const res = await fetchFn('https://kauth.kakao.com/oauth/token', {
    method: 'POST',
    headers: {'Content-Type': 'application/x-www-form-urlencoded;charset=utf-8'},
    body: new URLSearchParams({
      grant_type: 'authorization_code',
      client_id: restApiKey,
      redirect_uri: redirectUri,
      code,
      // 카카오 디벨로퍼스에서 REST API 키의 클라이언트 시크릿(카카오 로그인)을 켜 두었으면 꼭 보내야 한다.
      ...(clientSecret ? {client_secret: clientSecret} : {}),
    }).toString(),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok || !body.access_token) {
    throw new Error(`카카오 토큰 교환 응답 ${res.status} ${body.error || ''} ${body.error_description || ''}`.trim());
  }
  return body.access_token;
}

module.exports = {verifyKakaoToken, chooseUid, exchangeKakaoCode};
