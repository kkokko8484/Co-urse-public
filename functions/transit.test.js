// 버스·지하철 실시간 도착: cd functions && npm test
const test = require('node:test');
const assert = require('node:assert/strict');
const t = require('./transit');

test('지하철 노선 이름을 서울 API subwayId로', () => {
  assert.deepEqual(t.subwayIdsOf('2호선'), ['1002']);
  assert.deepEqual(t.subwayIdsOf('수도권 2호선'), ['1002']);
  assert.deepEqual(t.subwayIdsOf('경의중앙선'), ['1063']);
  assert.deepEqual(t.subwayIdsOf('신분당선'), ['1077']);
  assert.deepEqual(t.subwayIdsOf('수인분당선'), ['1075']);
});

test('다른 도시 지하철은 서울 노선으로 잡지 않는다 (부산 1호선 ≠ 서울 1호선)', () => {
  assert.deepEqual(t.subwayIdsOf('부산 1호선'), []);
  assert.deepEqual(t.subwayIdsOf('대구 3호선'), []);
  assert.deepEqual(t.subwayIdsOf('인천1호선'), []);
  assert.deepEqual(t.subwayIdsOf('서울 9호선'), ['1009']);
});

test('역 이름은 서울 API 이름으로', () => {
  assert.equal(t.subwayStationName('서울역'), '서울');
  assert.equal(t.subwayStationName('홍대입구'), '홍대입구');
  assert.equal(t.subwayStationName('총신대입구(이수)'), '총신대입구');
  assert.equal(t.subwayStationName('역삼'), '역삼');
});

const subwayJson = {
  errorMessage: {code: 'INFO-000'},
  realtimeArrivalList: [
    {subwayId: '1002', trainLineNm: '성수행 - 신촌방면', barvlDt: '0', arvlMsg2: '전역 도착', ordkey: '01000성수0'},
    {subwayId: '1002', trainLineNm: '성수행 - 합정방면', barvlDt: '180', arvlMsg2: '3분 후 (합정)', ordkey: '11003성수0'},
    {subwayId: '1002', trainLineNm: '성수행 - 신촌방면', barvlDt: '0', arvlMsg2: '[3]번째 전역 (아현)', ordkey: '02003성수0'},
    {subwayId: '1063', trainLineNm: '문산행 - 가좌방면', barvlDt: '240', arvlMsg2: '4분 후', ordkey: '01004문산0'},
  ],
};

test('지하철: 노선과 방면(다음 역)으로 두 대까지 고른다', () => {
  const got = t.pickSubway(subwayJson, {line: '2호선', next: '신촌'});
  assert.deepEqual(got, [
    {text: '전역 도착', sub: '성수행'},
    {text: '3정거장 전', sub: '성수행'},
  ]);
  assert.deepEqual(t.pickSubway(subwayJson, {line: '2호선', next: '합정역'}), [{text: '3분 후', sub: '성수행'}]);
  assert.deepEqual(t.pickSubway(subwayJson, {line: '2호선', next: '없는역'}), []);
  // 카카오 '충정로(경기대입구)' ↔ 서울 '충정로방면'
  const chungjeongro = {realtimeArrivalList: [{subwayId: '1002', trainLineNm: '성수행 - 충정로방면', barvlDt: '120', arvlMsg2: '2분 후'}]};
  assert.deepEqual(t.pickSubway(chungjeongro, {line: '2호선', next: '충정로(경기대입구)'}), [{text: '2분 후', sub: '성수행'}]);
});

test('버스 도착 메시지를 짧게', () => {
  assert.deepEqual(t.busArrival('3분12초후[2번째 전]'), {text: '3분 후', sub: '2정거장 전'});
  assert.deepEqual(t.busArrival('40초후[1번째 전]'), {text: '곧 도착', sub: '1정거장 전'});
  assert.deepEqual(t.busArrival('곧 도착'), {text: '곧 도착', sub: ''});
  assert.deepEqual(t.busArrival('운행종료'), {text: '운행종료', sub: ''});
  assert.equal(t.busArrival(''), null);
});

test('버스: 노선과 다음 정류소로 방향을 고른다', () => {
  const items = [
    {rtNm: '7016', nxtStn: '경복궁역', arrmsg1: '2분10초후[1번째 전]', arrmsg2: '12분후[6번째 전]'},
    {rtNm: '1020', nxtStn: '경복궁역', arrmsg1: '곧 도착', arrmsg2: '운행종료'},
  ];
  assert.deepEqual(t.pickBus(items, {line: '7016', next: '경복궁역'}), [
    {text: '2분 후', sub: '1정거장 전'},
    {text: '12분 후', sub: '6정거장 전'},
  ]);
  assert.equal(t.pickBus(items, {line: '7016', next: '반대편'}), null);
  // 카카오 '경복궁역2번출구' ↔ 서울 '경복궁역'
  assert.equal(t.pickBus(items, {line: '7016', next: '경복궁역2번출구'}).length, 2);
  assert.equal(t.pickBus(items, {line: '9999', next: '경복궁역'}), null);
});

/** 주소별로 정해 둔 답을 주는 가짜 fetch */
function fakeFetch(routes, calls = []) {
  return async (url) => {
    calls.push(url);
    const hit = Object.entries(routes).find(([k]) => url.includes(k));
    if (!hit) return {ok: false, status: 404, json: async () => ({})};
    return {ok: true, status: 200, json: async () => hit[1]};
  };
}

test('버스: 이름으로 찾은 정류소 중 맞는 방향의 답을 쓴다', async () => {
  const calls = [];
  const {arrivals} = t.createTransit({fetchFn: fakeFetch({
    getStationByName: {msgBody: {itemList: [
      {stNm: '통인시장종로구보건소', arsId: '01111'},
      {stNm: '통인시장종로구보건소', arsId: '01112'},
    ]}},
    'arsId=01111': {msgBody: {itemList: [{rtNm: '7016', nxtStn: '사직단', arrmsg1: '5분후[3번째 전]'}]}},
    'arsId=01112': {msgBody: {itemList: {rtNm: '7016', nxtStn: '경복궁역', arrmsg1: '1분5초후[1번째 전]'}}},
  }, calls)});
  const got = await arrivals([{kind: 'BUS', line: '7016', from: '통인시장종로구보건소', next: '경복궁역'}], {busKey: 'k', subwayKey: 's'});
  assert.deepEqual(got, [{ok: true, arrivals: [{text: '1분 후', sub: '1정거장 전'}]}]);
  assert.equal(calls.length, 3);
});

test('지하철 오류 코드·키 없음·모르는 종류는 ok:false', async () => {
  const {arrivals} = t.createTransit({fetchFn: fakeFetch({
    realtimeStationArrival: {code: 'ERROR-338', message: '인증키'},
  })});
  const got = await arrivals([
    {kind: 'SUBWAY', line: '2호선', from: '홍대입구', next: '신촌'},
    {kind: 'BUS', line: '7016', from: '어딘가', next: ''},
    {kind: 'TRAIN', line: 'KTX', from: '서울', next: ''},
  ], {subwayKey: 'x', busKey: ''});
  assert.deepEqual(got, [
    {ok: false, reason: 'ERROR-338'},
    {ok: false, reason: 'no-key'},
    {ok: false, reason: 'kind'},
  ]);
});

test('같은 질문은 30초 동안 다시 묻지 않는다', async () => {
  const calls = [];
  let clock = 0;
  const {arrivals} = t.createTransit({now: () => clock, fetchFn: fakeFetch({realtimeStationArrival: subwayJson}, calls)});
  const ride = [{kind: 'SUBWAY', line: '2호선', from: '홍대입구역', next: '신촌'}];
  await arrivals(ride, {subwayKey: 'k'});
  await arrivals(ride, {subwayKey: 'k'});
  assert.equal(calls.length, 1);
  clock = 31 * 1000;
  await arrivals(ride, {subwayKey: 'k'});
  assert.equal(calls.length, 2);
});

test('한 번에 4곳까지만 묻는다', async () => {
  const {arrivals} = t.createTransit({fetchFn: fakeFetch({realtimeStationArrival: subwayJson})});
  const many = Array.from({length: 7}, () => ({kind: 'SUBWAY', line: '2호선', from: '홍대입구', next: '신촌'}));
  assert.equal((await arrivals(many, {subwayKey: 'k'})).length, t.MAX_RIDES);
});

test('서울 밖 버스는 좌표로 TAGO 정류소를 찾고 그 노선 도착을 고른다 (2026-12-09)', async () => {
  const calls = [];
  const {arrivals} = t.createTransit({fetchFn: fakeFetch({
    getCrdntPrxmtSttnList: {response: {body: {items: {item: [
      // 길 건너 반대 방향 (이름은 같지만 더 멀다)
      {citycode: 21, nodeid: 'BSB2', nodenm: '서면역', gpslati: 35.1585, gpslong: 129.0601},
      {citycode: 21, nodeid: 'BSB1', nodenm: '서면역', gpslati: 35.15792, gpslong: 129.05932},
    ]}}}},
    'nodeId=BSB1': {response: {body: {items: {item: [
      {routeno: '81', arrtime: 300, arrprevstationcnt: 3},
      {routeno: '81', arrtime: 45, arrprevstationcnt: 1},
      {routeno: '52', arrtime: 60, arrprevstationcnt: 1},
    ]}}}},
  }, calls)});
  const got = await arrivals([{kind: 'BUS', line: '81', from: '서면역', next: '', x: 129.0593, y: 35.1579}], {busKey: 'k', subwayKey: 's'});
  assert.deepEqual(got, [{ok: true, arrivals: [{text: '곧 도착', sub: '1정거장 전'}, {text: '5분 후', sub: '3정거장 전'}]}]);
  assert.ok(calls.every((u) => !u.includes('ws.bus.go.kr')), '서울 API는 묻지 않는다');
});

test('서울 밖 버스는 TAGO 전용 키로, 서울 버스는 원래 버스 키로 묻는다 (2026-12-09)', async () => {
  const calls = [];
  const {arrivals} = t.createTransit({fetchFn: fakeFetch({}, calls)});
  await arrivals([
    {kind: 'BUS', line: '81', from: '서면역', next: '', x: 129.0593, y: 35.1579},
    {kind: 'BUS', line: '273', from: '홍대입구역', next: '', x: 126.9237, y: 37.5571},
  ], {busKey: 'SEOULKEY', tagoKey: 'TAGOKEY', subwayKey: 's'});
  const tago = calls.filter((u) => u.includes('apis.data.go.kr/1613000'));
  const seoul = calls.filter((u) => u.includes('ws.bus.go.kr'));
  assert.ok(tago.length > 0 && tago.every((u) => u.includes('serviceKey=TAGOKEY')));
  assert.ok(seoul.length > 0 && seoul.every((u) => u.includes('serviceKey=SEOULKEY')));
});

test('인증키 다듬기: 공백을 빼고 여러 번 이어 붙은 키는 한 번만 (2026-12-09)', () => {
  const k = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f91';
  assert.equal(t.cleanKey(k.repeat(6)), k);
  assert.equal(t.cleanKey(`  ${k}\n`), k);
  assert.equal(t.cleanKey(k), k);
  assert.equal(t.cleanKey('abcabcabc'), 'abcabcabc', '짧은 반복은 키로 보지 않는다');
  assert.equal(t.cleanKey(undefined), '');
});

test('부산 지하철은 서울 API에 묻지 않고 other-city', async () => {
  const calls = [];
  const {arrivals} = t.createTransit({fetchFn: fakeFetch({}, calls)});
  const got = await arrivals([{kind: 'SUBWAY', line: '부산 1호선', from: '서면', next: '범내골'}], {busKey: 'k', subwayKey: 's'});
  assert.deepEqual(got, [{ok: false, reason: 'other-city'}]);
  assert.equal(calls.length, 0);
});
