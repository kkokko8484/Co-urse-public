// 약속 시간 날씨 (앱 lib/models/weather.dart와 같은 기준): cd functions && npm test
const test = require('node:test');
const assert = require('node:assert/strict');
const w = require('./weather');

/** 한국 시각 y-m-d h:00 → kst Date */
const kst = (y, m, d, h = 0, min = 0) => new Date(Date.UTC(y, m - 1, d, h, min));

/** Open-Meteo 예보 답 (그날 0~23시). 시간마다 같은 값 */
function forecastJson(day, {pop = 0, code = 0, temp = 10, feels = temp, precip = 0, days = 1} = {}) {
  const time = [];
  for (let i = 0; i < 24 * days; i++) {
    const t = new Date(Date.UTC(day[0], day[1] - 1, day[2], i));
    time.push(t.toISOString().slice(0, 16));
  }
  const fill = (v) => time.map(() => v);
  return {
    hourly: {
      time,
      temperature_2m: fill(temp),
      apparent_temperature: fill(feels),
      precipitation_probability: fill(pop),
      precipitation: fill(precip),
      weather_code: fill(code),
    },
  };
}

function airJson(day, {pm10 = 20, pm25 = 10} = {}) {
  const f = forecastJson(day);
  return {hourly: {time: f.hourly.time, pm10: f.hourly.time.map(() => pm10), pm2_5: f.hourly.time.map(() => pm25)}};
}

test('WMO 코드 → 하늘', () => {
  assert.equal(w.skyOf(0), 'clear');
  assert.equal(w.skyOf(2), 'partly');
  assert.equal(w.skyOf(3), 'cloudy');
  assert.equal(w.skyOf(45), 'fog');
  assert.equal(w.skyOf(53), 'drizzle');
  assert.equal(w.skyOf(63), 'rain');
  assert.equal(w.skyOf(81), 'rain');
  assert.equal(w.skyOf(73), 'snow');
  assert.equal(w.skyOf(95), 'thunder');
  assert.equal(w.skyOf(null), null);
  assert.equal(w.skyOf(42), null);
});

test('비 올 시간 판단은 앱과 같다 (확률 60% 이상, 40% 이상이면 비 코드나 0.5mm)', () => {
  assert.equal(w.isWet({rainChance: 60, code: 3}), true);
  assert.equal(w.isWet({rainChance: 45, code: 3}), false);
  assert.equal(w.isWet({rainChance: 45, code: 61}), true);
  assert.equal(w.isWet({rainChance: 45, code: 3, precip: 0.6}), true);
  assert.equal(w.isWet({rainChance: 30, code: 63}), false);
  assert.equal(w.isWet({rainChance: null, code: 63}), true);
  assert.equal(w.isSnowy({rainChance: 80, code: 73}), true);
  assert.equal(w.isSnowy({rainChance: 80, code: 63, temp: -1}), true);
  assert.equal(w.isSnowy({rainChance: 80, code: 63, temp: 3}), false);
});

test('예보·미세먼지 답을 시각끼리 붙이고 약속 시간만 자른다', () => {
  const hours = w.parseHours(forecastJson([2026, 12, 8], {pop: 20}), airJson([2026, 12, 8], {pm10: 90}));
  assert.equal(hours.length, 24);
  assert.equal(hours[14].time.getTime(), kst(2026, 12, 8, 14).getTime());
  assert.equal(hours[14].pm10, 90);
  assert.equal(hours[14].rainChance, 20);
  const cut = w.cutHours(hours, kst(2026, 12, 8, 14, 30), kst(2026, 12, 8, 17));
  assert.deepEqual(cut.map((h) => h.time.getUTCHours()), [14, 15, 16]);
  assert.deepEqual(w.parseHours({}, null), []);
  assert.deepEqual(w.parseHours({hourly: {time: 'x'}}), []);
});

test('한 줄 요약: 비, 미세먼지, 추위, 비 코드인데 확률 낮음', () => {
  const at = (opts) => w.summarize(w.parseHours(forecastJson([2026, 12, 8], opts)).slice(14, 17));
  const rain = at({pop: 80, code: 63, temp: 5});
  assert.equal(rain.concern, 'rain');
  assert.equal(rain.skyLabel, '비 80%');
  assert.equal(rain.tempLabel, '5°');
  assert.equal(w.weatherText(rain), '비 80%, 5° · 우산을 챙기세요');

  const light = at({pop: 30, code: 61, temp: 5});
  assert.equal(light.concern, null);
  assert.equal(light.skyLabel, '흐림'); // 경고 없이 '비'라고 쓰지 않는다
  assert.equal(w.weatherText(light), '흐림, 5°');

  const cold = at({code: 0, temp: -8, feels: -13});
  assert.equal(cold.concern, 'cold');
  assert.equal(w.weatherText(cold), '맑음, -8° · 따뜻하게 입고 오세요');

  const dusty = w.summarize(
    w.parseHours(forecastJson([2026, 12, 8], {code: 1, temp: 12}), airJson([2026, 12, 8], {pm10: 120})).slice(14, 17),
  );
  assert.equal(dusty.concern, 'dust');
  assert.equal(w.weatherText(dusty), '맑음, 12° · 미세먼지 나쁨 · 마스크를 챙기세요');

  assert.equal(w.summarize([]), null);
  assert.equal(w.weatherText(null), '');
});

test('기온이 시간마다 다르면 "3~6°"', () => {
  const f = forecastJson([2026, 12, 8], {code: 2});
  f.hourly.temperature_2m = f.hourly.temperature_2m.map((_, i) => i / 4);
  const s = w.summarize(w.cutHours(w.parseHours(f), kst(2026, 12, 8, 12), kst(2026, 12, 8, 24)));
  assert.equal(s.tempLabel, '3~6°');
  assert.equal(s.skyLabel, '구름 조금');
});

test('예보 받기: 주소, 미세먼지는 5일 안만, 16일 넘거나 지난 약속은 안 받는다, 실패하면 null', async () => {
  const now = new Date(Date.UTC(2026, 11, 7, 11)); // 한국 12/7 20:00
  const asked = [];
  const fetchImpl = async (url) => {
    asked.push(url);
    const u = new URL(url);
    const start = u.searchParams.get('start_date').split('-').map(Number);
    const days = (Date.parse(u.searchParams.get('end_date')) - Date.parse(u.searchParams.get('start_date'))) / 86400000 + 1;
    if (u.hostname.startsWith('air-quality')) return {ok: true, json: async () => airJson(start, {pm10: 100})};
    return {ok: true, json: async () => forecastJson(start, {pop: 70, code: 61, temp: 4, days})};
  };

  const tomorrow = await w.courseWeather({lat: 37.5796, lng: 126.977, from: kst(2026, 12, 8, 14), to: kst(2026, 12, 8, 17), now, fetchImpl});
  assert.equal(w.weatherText(tomorrow), '비 70%, 4° · 미세먼지 나쁨 · 우산을 챙기세요');
  assert.equal(asked.length, 2);
  const f = new URL(asked.find((u) => u.includes('/v1/forecast')));
  assert.equal(f.searchParams.get('latitude'), '37.5796');
  assert.equal(f.searchParams.get('longitude'), '126.9770');
  assert.equal(f.searchParams.get('timezone'), 'Asia/Seoul');
  assert.equal(f.searchParams.get('start_date'), '2026-12-08');
  assert.equal(f.searchParams.get('end_date'), '2026-12-08');

  // 자정을 넘기는 약속은 이틀치를 받는다
  asked.length = 0;
  const late = await w.courseWeather({lat: 37.5, lng: 127, from: kst(2026, 12, 8, 22), to: kst(2026, 12, 9, 1), now, fetchImpl});
  assert.equal(new URL(asked[0]).searchParams.get('end_date'), '2026-12-09');
  assert.ok(late);

  // 6일 뒤는 미세먼지를 묻지 않는다
  asked.length = 0;
  const later = await w.courseWeather({lat: 37.5, lng: 127, from: kst(2026, 12, 13, 14), to: kst(2026, 12, 13, 16), now, fetchImpl});
  assert.equal(asked.length, 1);
  assert.equal(later.airLabel, null);

  asked.length = 0;
  assert.equal(await w.courseWeather({lat: 37.5, lng: 127, from: kst(2026, 12, 23, 14), to: kst(2026, 12, 23, 16), now, fetchImpl}), null);
  assert.equal(await w.courseWeather({lat: 37.5, lng: 127, from: kst(2026, 12, 6, 14), to: kst(2026, 12, 6, 16), now, fetchImpl}), null);
  assert.equal(asked.length, 0);

  const broken = async () => {
    throw new Error('offline');
  };
  assert.equal(await w.courseWeather({lat: 37.5, lng: 127, from: kst(2026, 12, 8, 14), to: kst(2026, 12, 8, 16), now, fetchImpl: broken}), null);
  const refused = async () => ({ok: false, json: async () => ({})});
  assert.equal(await w.courseWeather({lat: 37.5, lng: 127, from: kst(2026, 12, 8, 14), to: kst(2026, 12, 8, 16), now, fetchImpl: refused}), null);
  assert.equal(await w.courseWeather({lat: NaN, lng: 127, from: kst(2026, 12, 8, 14), to: kst(2026, 12, 8, 16), now, fetchImpl}), null);
});
