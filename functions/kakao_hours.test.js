const test = require('node:test');
const assert = require('node:assert');
const {createKakaoHours, periodsOf, photoOf, placeOf} = require('./kakao_hours');

const day = (desc, time) => time ? {day_of_the_week_desc: desc, on_days: {start_end_time_desc: time}} : {day_of_the_week_desc: desc, off_days_desc: '휴무일'};

test('연희김밥: 평일 09~19, 토 09~14, 일 휴무', () => {
  const periods = periodsOf({week_from_today: {week_periods: [
    {days: [day('목(12/10)', '09:00 ~ 19:00'), day('토(12/12)', '09:00 ~ 14:00')]},
    {days: [day('일(12/13)')]},
  ]}});
  assert.deepStrictEqual(periods, [[4, 540, 4, 1140], [6, 540, 6, 840]]);
});

test('자정 넘겨 닫음·24시간·24:00', () => {
  const periods = periodsOf({week_from_today: {week_periods: [{days: [
    day('금(12/11)', '18:00 ~ 02:00'), day('토(12/12)', '24시간 영업'), day('월(12/14)', '11:00 ~ 24:00'),
  ]}]}});
  assert.deepStrictEqual(periods, [[5, 1080, 6, 120], [6, 0, 0, 0], [1, 660, 2, 0]]);
});

test('영업시간 정보가 없으면 null', () => {
  assert.strictEqual(periodsOf(undefined), null);
  assert.strictEqual(periodsOf({headline: {}}), null);
});

test('사진은 https로 첫 장', () => {
  assert.strictEqual(photoOf({photos: {photos: [{url: 'http://t1.kakaocdn.net/a.jpg'}]}}), 'https://t1.kakaocdn.net/a.jpg');
  assert.strictEqual(photoOf({}), '');
});

test('숫자 id만, 같은 가게는 기억해서 한 번만 묻는다', async () => {
  let calls = 0;
  const svc = createKakaoHours({fetchImpl: async () => {
    calls++;
    return {ok: true, json: async () => ({open_hours: {week_from_today: {week_periods: [{days: [day('목(1)', '09:00 ~ 19:00')]}]}}})};
  }});
  const a = await svc.places({ids: ['123', 'abc', '123']});
  assert.deepStrictEqual(Object.keys(a.places), ['123']);
  await svc.places({ids: ['123']});
  assert.strictEqual(calls, 1);
});

test('콜린 답 전체 읽기 (평점·장점·시설·좌석·메뉴·방문자·출구)', () => {
  const fs = require('node:fs');
  const path = require('node:path');
  const file = path.join(__dirname, 'testdata', 'kakao_panel_colline.json');
  const p = placeOf(JSON.parse(fs.readFileSync(file, 'utf8')));
  assert.strictEqual(p.rating, 3.8);
  assert.strictEqual(p.reviews, 151);
  assert.deepStrictEqual(p.strengths.slice(0, 2).map((s) => s.name), ['분위기', '맛']);
  assert.strictEqual(p.facilities.pet, true);
  assert.strictEqual(p.facilities.parking, false);
  assert.deepStrictEqual(p.seats, ['테라스', '단체석']);
  assert.ok(p.notes.some((n) => n.text.includes('화장실 남녀분리')));
  assert.ok(p.menu.some((m) => m.name.includes('홍시빙수') && m.price === 12000));
  assert.strictEqual(p.visitors.length, 7);
  assert.strictEqual(p.visitors[4].length, 24);
  assert.strictEqual(p.subway.station, '상수역');
  assert.ok(p.photos.length > 1 && p.photos.every((u) => u.startsWith('https://')));
  assert.ok(p.moods.includes('아늑한'));
});

test('1분 호출 수 제한: 로그인 안 하면 적게, 1분 지나면 다시', () => {
  const {createRateLimit} = require('./kakao_hours');
  let t = 0;
  const limit = createRateLimit({perMinuteUser: 3, perMinuteAnon: 2, now: () => t});
  assert.ok(limit.allow('ip:1', false));
  assert.ok(limit.allow('ip:1', false));
  assert.ok(!limit.allow('ip:1', false));
  assert.ok(limit.allow('ip:2', false));
  assert.ok(limit.allow('u:a', true) && limit.allow('u:a', true) && limit.allow('u:a', true));
  assert.ok(!limit.allow('u:a', true));
  t = 61 * 1000;
  assert.ok(limit.allow('ip:1', false));
});
