// 대중교통 길찾기 (웹 앱용): cd functions && npm test
const test = require('node:test');
const assert = require('node:assert/strict');
const r = require('./route');

const ikseon = {startX: 126.9897, startY: 37.5741, endX: 127.0374, endY: 37.5444};

/** 카카오 대중교통 길찾기 답 (12/03 받은 모양). 경로마다 (초, 요금) */
function kakaoAnswer(routes) {
  return {
    status: 'OK',
    properties: {total: routes.length, landingURL: 'https://map.kakao.com/link/by/traffic/test'},
    routes: routes.map(([seconds, fare]) => ({
      properties: {type: 'SUBWAY', totalDistance: 9770, totalTime: seconds, transfers: 1, fare: {value: fare}},
      steps: [{properties: {type: 'WALKING', time: 120}}],
    })),
  };
}

function fakeFetch(answers) {
  const calls = [];
  const fetchFn = async (url, options) => {
    calls.push({url: new URL(url), options});
    const [status, body] = answers.length > 1 ? answers.shift() : answers[0];
    return {ok: status >= 200 && status < 300, status, json: async () => body};
  };
  return {fetchFn, calls};
}

test('요청 좌표: 숫자·한국 안·80km 안만 받는다', () => {
  assert.deepEqual(r.readPoints(ikseon), ikseon);
  assert.deepEqual(r.readPoints({startX: '126.989712', startY: 37.57411, endX: 127.0374, endY: 37.5444}).startX, 126.98971);
  assert.equal(r.readPoints({...ikseon, endY: undefined}), null);
  assert.equal(r.readPoints({...ikseon, startX: 'abc'}), null);
  assert.equal(r.readPoints({...ikseon, endX: 139.7, endY: 35.6}), null, '도쿄');
  assert.equal(r.readPoints({...ikseon, endX: 129.07, endY: 35.18}), null, '부산은 80km 넘음');
  assert.equal(r.readPoints(null), null);
});

test('가장 빠른 경로 하나와 카카오맵 링크만 남긴다', () => {
  const got = r.fastestOnly(kakaoAnswer([[2600, 1650], [2200, 1550], [2400, 1550]]));
  assert.equal(got.routes.length, 1);
  assert.equal(got.routes[0].properties.totalTime, 2200);
  assert.ok(Array.isArray(got.routes[0].steps), '걷기·타기 단계는 그대로');
  assert.deepEqual(got.properties, {landingURL: 'https://map.kakao.com/link/by/traffic/test'});
  assert.equal(r.fastestOnly({status: 'OK', routes: []}), null);
  assert.equal(r.fastestOnly(null), null);
});

test('카카오에 키를 붙여 묻고, 같은 구간은 10분 동안 다시 묻지 않는다', async () => {
  let clock = 1000;
  const {fetchFn, calls} = fakeFetch([[200, kakaoAnswer([[2200, 1550]])]]);
  const finder = r.createRoute({fetchFn, now: () => clock});

  const first = await finder.route(ikseon, {restKey: 'test-key'});
  assert.equal(first.ok, true);
  assert.equal(JSON.parse(first.json).routes[0].properties.totalTime, 2200);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url.host, 'dapi.kakao.com');
  assert.equal(calls[0].url.pathname, '/v2/routing/publictraffic');
  assert.equal(calls[0].url.searchParams.get('start_x'), '126.9897');
  assert.equal(calls[0].url.searchParams.get('end_y'), '37.5444');
  assert.equal(calls[0].options.headers.Authorization, 'KakaoAK test-key');

  clock += 9 * 60 * 1000;
  await finder.route(ikseon, {restKey: 'test-key'});
  assert.equal(calls.length, 1, '10분 안');
  clock += 2 * 60 * 1000;
  await finder.route(ikseon, {restKey: 'test-key'});
  assert.equal(calls.length, 2, '10분 지남');
});

test('오류는 앱이 쉬는 시간을 정할 이유만 돌려준다', async () => {
  const quota = r.createRoute(fakeFetch([[400, {code: -10, msg: 'API limit has been exceeded.'}]]));
  assert.deepEqual(await quota.route(ikseon, {restKey: 'k'}), {ok: false, reason: 'quota'});
  const key = r.createRoute(fakeFetch([[401, {code: -401}]]));
  assert.deepEqual(await key.route(ikseon, {restKey: 'k'}), {ok: false, reason: 'key'});
  const busy = r.createRoute(fakeFetch([[429, null]]));
  assert.deepEqual(await busy.route(ikseon, {restKey: 'k'}), {ok: false, reason: 'busy'});
  const broken = r.createRoute({fetchFn: async () => { throw new Error('network'); }});
  assert.deepEqual(await broken.route(ikseon, {restKey: 'k'}), {ok: false, reason: 'error'});
  const none = r.createRoute(fakeFetch([[200, {status: 'OK', routes: []}]]));
  assert.deepEqual(await none.route(ikseon, {restKey: 'k'}), {ok: false, reason: 'no-route'});
});

test('잘못된 좌표나 키가 없으면 카카오에 묻지 않는다', async () => {
  const {fetchFn, calls} = fakeFetch([[200, kakaoAnswer([[2200, 1550]])]]);
  const finder = r.createRoute({fetchFn});
  assert.deepEqual(await finder.route({startX: 1}, {restKey: 'k'}), {ok: false, reason: 'bad'});
  assert.deepEqual(await finder.route(ikseon, {restKey: ''}), {ok: false, reason: 'no-key'});
  assert.equal(calls.length, 0);
});
