const test = require('node:test');
const assert = require('node:assert');
const {verifyKakaoToken, chooseUid} = require('./kakao');

const APP_ID = 123456;

/** 카카오 API 대신: 주소별로 정해 둔 응답을 돌려준다. */
function fakeFetch(routes) {
  const calls = [];
  const fn = async (url, options) => {
    calls.push({url, auth: options.headers.Authorization});
    const path = url.replace('https://kapi.kakao.com', '');
    const r = routes[path];
    if (!r) return {ok: false, status: 404, json: async () => ({})};
    return {ok: r.status === undefined, status: r.status || 200, json: async () => r.body};
  };
  fn.calls = calls;
  return fn;
}

const okInfo = {body: {id: 42, app_id: APP_ID, expires_in: 3600}};
const okMe = {
  body: {
    id: 42,
    kakao_account: {
      email: 'a@kakao.com',
      is_email_verified: true,
      profile: {nickname: '민진', profile_image_url: 'https://img/p.jpg'},
    },
  },
};

test('토큰 확인: 우리 앱 토큰이면 카카오 회원 정보', async () => {
  const fetchFn = fakeFetch({'/v1/user/access_token_info': okInfo, '/v2/user/me': okMe});
  const user = await verifyKakaoToken('tok', String(APP_ID), fetchFn);
  assert.deepStrictEqual(user, {
    kakaoId: '42',
    nickname: '민진',
    email: 'a@kakao.com',
    profileImage: 'https://img/p.jpg',
  });
  assert.ok(fetchFn.calls.every((c) => c.auth === 'Bearer tok'));
});

test('토큰 확인: 다른 앱에서 받은 토큰은 거절', async () => {
  const fetchFn = fakeFetch({
    '/v1/user/access_token_info': {body: {id: 42, app_id: 999}},
    '/v2/user/me': okMe,
  });
  await assert.rejects(verifyKakaoToken('tok', String(APP_ID), fetchFn), /다른 앱/);
});

test('토큰 확인: 만료·가짜 토큰(카카오가 401)은 거절', async () => {
  const fetchFn = fakeFetch({'/v1/user/access_token_info': {status: 401, body: {}}});
  await assert.rejects(verifyKakaoToken('bad', String(APP_ID), fetchFn), (e) => e.status === 401);
});

test('토큰 확인: 앱 id 설정이 없으면 아무 토큰도 받지 않는다', async () => {
  const fetchFn = fakeFetch({'/v1/user/access_token_info': okInfo, '/v2/user/me': okMe});
  await assert.rejects(verifyKakaoToken('tok', '', fetchFn), /KAKAO_APP_ID/);
});

test('토큰 확인: 인증 안 된 이메일·동의 안 한 항목은 null', async () => {
  const fetchFn = fakeFetch({
    '/v1/user/access_token_info': okInfo,
    '/v2/user/me': {body: {id: 42, kakao_account: {email: 'x@y.com', is_email_verified: false}}},
  });
  const user = await verifyKakaoToken('tok', String(APP_ID), fetchFn);
  assert.strictEqual(user.email, null);
  assert.strictEqual(user.nickname, null);
  assert.strictEqual(user.profileImage, null);
});

test('계정 고르기: 전에 로그인한 카카오 계정이면 그 계정', () => {
  assert.strictEqual(
    chooseUid({mappedUid: 'old', callerUid: 'guest', callerProvider: 'anonymous', kakaoId: '42'}),
    'old',
  );
});

test('계정 고르기: 처음이고 게스트로 모임 참여 중이면 그 게스트 계정', () => {
  assert.strictEqual(
    chooseUid({mappedUid: null, callerUid: 'guest', callerProvider: 'anonymous', kakaoId: '42'}),
    'guest',
  );
});

test('계정 고르기: 처음이고 게스트가 아니면 새 계정', () => {
  assert.strictEqual(chooseUid({mappedUid: null, kakaoId: '42'}), 'kakao:42');
  // 다른 회원으로 로그인한 채 눌렀어도 그 회원 계정을 가져가지 않는다.
  assert.strictEqual(
    chooseUid({mappedUid: null, callerUid: 'member', callerProvider: 'password', kakaoId: '42'}),
    'kakao:42',
  );
});

// ── 웹 카카오 로그인: 인가 코드 → 카카오 토큰 ──
const {exchangeKakaoCode} = require('./kakao');

test('인가 코드를 REST 키·돌아올 주소와 함께 보내 토큰을 받는다', async () => {
  let sent;
  const fetchFn = async (url, options) => {
    sent = {url, options};
    return {ok: true, status: 200, json: async () => ({access_token: 'tok'})};
  };
  const token = await exchangeKakaoCode(
    {code: 'c1', redirectUri: 'https://course-80961.web.app/kakao_callback.html', restApiKey: 'rest'},
    fetchFn,
  );
  assert.strictEqual(token, 'tok');
  assert.strictEqual(sent.url, 'https://kauth.kakao.com/oauth/token');
  const body = new URLSearchParams(sent.options.body);
  assert.strictEqual(body.get('grant_type'), 'authorization_code');
  assert.strictEqual(body.get('client_id'), 'rest');
  assert.strictEqual(body.get('code'), 'c1');
  assert.strictEqual(body.get('redirect_uri'), 'https://course-80961.web.app/kakao_callback.html');
});

test('카카오가 거절하면 오류', async () => {
  const fetchFn = async () => ({ok: false, status: 400, json: async () => ({error: 'invalid_grant'})});
  await assert.rejects(
    exchangeKakaoCode({code: 'x', redirectUri: 'r', restApiKey: 'rest'}, fetchFn),
    /invalid_grant/,
  );
});

test('REST 키가 없으면 오류', async () => {
  await assert.rejects(exchangeKakaoCode({code: 'x', redirectUri: 'r', restApiKey: ''}), /KAKAO_REST_API_KEY/);
});

test('클라이언트 시크릿이 있으면 같이 보낸다', async () => {
  let body;
  const fetchFn = async (url, options) => {
    body = new URLSearchParams(options.body);
    return {ok: true, status: 200, json: async () => ({access_token: 'tok'})};
  };
  await exchangeKakaoCode({code: 'c', redirectUri: 'r', restApiKey: 'rest', clientSecret: 'sec'}, fetchFn);
  assert.strictEqual(body.get('client_secret'), 'sec');
  await exchangeKakaoCode({code: 'c', redirectUri: 'r', restApiKey: 'rest'}, fetchFn);
  assert.strictEqual(body.get('client_secret'), null);
});
