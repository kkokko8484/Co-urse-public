/**
 * 약속 시간 날씨 (docs/specs/weather.md). 앱(lib/models/weather.dart, lib/services/weather_service.dart)과
 * 같은 기준으로 Open-Meteo 예보(키 없음, CC BY 4.0)를 받아 한 줄로 만든다. 약속 전날 알림(reminders.js)이 쓴다.
 *
 * 시각은 모두 "한국 시각을 UTC 칸에 담은 Date"(kst)로 다룬다. kst.getUTCHours()가 한국 시각의 시.
 * (서버는 UTC로 돌아서 getHours()를 쓰면 9시간 어긋난다)
 */
const FORECAST_URL = 'https://api.open-meteo.com/v1/forecast';
const AIR_URL = 'https://air-quality-api.open-meteo.com/v1/air-quality';

const KST_MS = 9 * 3600 * 1000;
const HOUR_MS = 3600 * 1000;
const DAY_MS = 24 * HOUR_MS;

/** 예보는 오늘부터 16일, 미세먼지는 5일까지 (앱 WeatherService.forecastDays·airDays와 같다) */
const FORECAST_DAYS = 16;
const AIR_DAYS = 5;
const TIMEOUT_MS = 6000;

/** 아주 춥거나 더운 날로 볼 체감 온도 (CourseWeather.coldFeels·hotFeels) */
const COLD_FEELS = -10;
const HOT_FEELS = 33;

/** 실제 시각 → 한국 시각 */
function toKst(instant) {
  return new Date(instant.getTime() + KST_MS);
}

/** 한국 시각 → 실제 시각 */
function fromKst(kst) {
  return new Date(kst.getTime() - KST_MS);
}

/** 'YYYY-MM-DD' */
function ymd(kst) {
  return kst.toISOString().slice(0, 10);
}

/** 그날 0시 (한국 시각) */
function startOfDay(kst) {
  return new Date(Date.UTC(kst.getUTCFullYear(), kst.getUTCMonth(), kst.getUTCDate()));
}

// ── 하늘·미세먼지 (Sky, AirGrade와 같은 기준) ──

const SKIES = ['clear', 'partly', 'cloudy', 'fog', 'drizzle', 'rain', 'snow', 'thunder'];
const SKY_LABEL = {
  clear: '맑음', partly: '구름 조금', cloudy: '흐림', fog: '안개',
  drizzle: '이슬비', rain: '비', snow: '눈', thunder: '뇌우',
};

/** WMO 날씨 코드 → 하늘 (모르는 코드면 null) */
function skyOf(code) {
  if (code == null || !Number.isFinite(code)) return null;
  if (code <= 1) return 'clear';
  if (code === 2) return 'partly';
  if (code === 3) return 'cloudy';
  if (code === 45 || code === 48) return 'fog';
  if (code >= 51 && code <= 57) return 'drizzle';
  if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return 'rain';
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return 'snow';
  if (code >= 95 && code <= 99) return 'thunder';
  return null;
}

const skyRank = (sky) => SKIES.indexOf(sky);
const isWetSky = (sky) => sky != null && skyRank(sky) >= skyRank('drizzle');

const AIR_LABEL = ['좋음', '보통', '나쁨', '매우 나쁨'];

/** 미세먼지 등급 0 좋음 ~ 3 매우 나쁨 (환경부 기준) */
function pm10Grade(v) {
  if (v == null || !Number.isFinite(v) || v < 0) return null;
  if (v <= 30) return 0;
  if (v <= 80) return 1;
  if (v <= 150) return 2;
  return 3;
}

function pm25Grade(v) {
  if (v == null || !Number.isFinite(v) || v < 0) return null;
  if (v <= 15) return 0;
  if (v <= 35) return 1;
  if (v <= 75) return 2;
  return 3;
}

function worstGrade(a, b) {
  if (a == null) return b;
  if (b == null) return a;
  return Math.max(a, b);
}

// ── 한 시간 (HourWeather) ──

/** 비·눈이 올 것 같은 시간인지 (HourWeather.wet과 같은 기준) */
function isWet(hour) {
  const wetCode = isWetSky(skyOf(hour.code));
  const mm = hour.precip ?? 0;
  const pop = hour.rainChance;
  if (pop == null) return wetCode || mm >= 0.5;
  return pop >= 60 || (pop >= 40 && (wetCode || mm >= 0.5));
}

function isSnowy(hour) {
  const sky = skyOf(hour.code);
  return isWet(hour) && (sky === 'snow' || (isWetSky(sky) && (hour.temp ?? 10) <= 0));
}

const airOf = (hour) => worstGrade(pm10Grade(hour.pm10), pm25Grade(hour.pm25));

// ── 예보 받기 ──

const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);

/** '2026-12-08T14:00'(한국 시각, 시간대 없음) → kst Date */
function parseTime(text) {
  if (typeof text !== 'string') return null;
  const t = Date.parse(`${text}${text.length === 16 ? ':00' : ''}Z`);
  return Number.isNaN(t) ? null : new Date(t);
}

/** Open-Meteo 답(예보, 미세먼지) → 시간별 예보 (WeatherService.parse와 같다) */
function parseHours(forecast, air) {
  const hourly = forecast && forecast.hourly;
  if (!hourly || !Array.isArray(hourly.time)) return [];
  const pm = new Map();
  const airHourly = air && air.hourly;
  if (airHourly && Array.isArray(airHourly.time)) {
    airHourly.time.forEach((t, i) => {
      const time = parseTime(t);
      if (!time) return;
      pm.set(time.getTime(), {
        pm10: num((airHourly.pm10 || [])[i]),
        pm25: num((airHourly.pm2_5 || [])[i]),
      });
    });
  }
  const at = (key, i) => (Array.isArray(hourly[key]) ? num(hourly[key][i]) : null);
  const hours = [];
  hourly.time.forEach((t, i) => {
    const time = parseTime(t);
    if (!time) return;
    const pop = at('precipitation_probability', i);
    const dust = pm.get(time.getTime()) || {};
    hours.push({
      time,
      temp: at('temperature_2m', i),
      feelsLike: at('apparent_temperature', i),
      rainChance: pop == null ? null : Math.round(pop),
      precip: at('precipitation', i),
      code: at('weather_code', i),
      pm10: dust.pm10 ?? null,
      pm25: dust.pm25 ?? null,
    });
  });
  return hours;
}

/** 약속 시간([from], [to])에 걸치는 시간만 (WeatherService.cut) */
function cutHours(hours, from, to) {
  return hours.filter((h) => h.time.getTime() < to.getTime() && h.time.getTime() + HOUR_MS > from.getTime());
}

// ── 한 줄로 (CourseWeather) ──

/**
 * 시간별 예보 → 날씨 한 줄 재료. 시간이 없으면 null.
 * @returns {{concern: (string|null), skyLabel: string, tempLabel: string, airLabel: (string|null), airBad: boolean, tip: string}|null}
 */
function summarize(hours) {
  if (!Array.isArray(hours) || hours.length === 0) return null;
  const values = (key) => hours.map((h) => h[key]).filter((v) => v != null);
  const temps = values('temp');
  const feels = values('feelsLike');
  const pops = values('rainChance');
  const minTemp = temps.length ? Math.min(...temps) : null;
  const maxTemp = temps.length ? Math.max(...temps) : null;
  const minFeels = feels.length ? Math.min(...feels) : minTemp;
  const maxFeels = feels.length ? Math.max(...feels) : maxTemp;
  const maxPop = pops.length ? Math.max(...pops) : null;

  let air = null;
  for (const h of hours) air = worstGrade(air, airOf(h));
  const airBad = air != null && air >= 2;

  const wetHours = hours.filter(isWet);
  let concern = null;
  if (wetHours.length) concern = wetHours.some(isSnowy) ? 'snow' : 'rain';
  else if (airBad) concern = 'dust';
  else if (minFeels != null && minFeels <= COLD_FEELS) concern = 'cold';
  else if (maxFeels != null && maxFeels >= HOT_FEELS) concern = 'heat';

  let skyLabel;
  if (concern === 'rain' || concern === 'snow') {
    const word = concern === 'snow' ? '눈' : '비';
    skyLabel = maxPop != null && maxPop > 0 ? `${word} ${maxPop}%` : `${word} 예보`;
  } else {
    // 비가 올 것 같지 않으면 비 코드가 있어도 '흐림'까지만 (CourseWeather.sky)
    let worst = null;
    for (const h of hours) {
      let s = skyOf(h.code);
      if (s == null) continue;
      if (isWetSky(s)) s = 'cloudy';
      if (worst == null || skyRank(s) > skyRank(worst)) worst = s;
    }
    skyLabel = worst ? SKY_LABEL[worst] : '';
  }

  let tempLabel = '';
  if (minTemp != null && maxTemp != null) {
    const a = Math.round(minTemp);
    const b = Math.round(maxTemp);
    tempLabel = a === b ? `${a}°` : `${a}~${b}°`;
  }

  const tip = {
    rain: '우산을 챙기세요',
    snow: '우산을 챙기세요',
    dust: '마스크를 챙기세요',
    cold: '따뜻하게 입고 오세요',
    heat: '물을 챙기세요',
  }[concern] || '';

  return {
    concern,
    skyLabel,
    tempLabel,
    airLabel: air == null ? null : `미세먼지 ${AIR_LABEL[air]}`,
    airBad,
    tip,
  };
}

/** 알림에 붙일 한 줄: "비 70%, 3~6° · 우산을 챙기세요" / "맑음, 2~7° · 미세먼지 나쁨 · 마스크를 챙기세요" */
function weatherText(summary) {
  if (!summary) return '';
  const head = [summary.skyLabel, summary.tempLabel].filter(Boolean).join(', ');
  const parts = [head];
  // 미세먼지는 나쁠 때만 (좋음·보통까지 쓰면 길다)
  if (summary.airBad && summary.airLabel) parts.push(summary.airLabel);
  if (summary.tip) parts.push(summary.tip);
  return parts.filter(Boolean).join(' · ');
}

async function getJson(url, fetchImpl) {
  try {
    const res = await fetchImpl(url, {signal: AbortSignal.timeout(TIMEOUT_MS)});
    if (!res.ok) return null;
    const body = await res.json();
    return body && typeof body === 'object' ? body : null;
  } catch (e) {
    return null;
  }
}

function query(params) {
  return Object.entries(params).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
}

function forecastUrl(lat, lng, startDay, endDay) {
  return `${FORECAST_URL}?${query({
    latitude: lat.toFixed(4),
    longitude: lng.toFixed(4),
    hourly: 'temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code',
    timezone: 'Asia/Seoul',
    start_date: startDay,
    end_date: endDay,
  })}`;
}

function airUrl(lat, lng, startDay, endDay) {
  return `${AIR_URL}?${query({
    latitude: lat.toFixed(4),
    longitude: lng.toFixed(4),
    hourly: 'pm10,pm2_5',
    timezone: 'Asia/Seoul',
    start_date: startDay,
    end_date: endDay,
  })}`;
}

/**
 * 약속 시간 날씨. 못 받으면(지난 약속, 16일보다 먼 약속, 연결 문제) null.
 * @param {{lat: number, lng: number, from: Date, to: Date, now: Date, fetchImpl?: Function}} args
 *   from·to는 한국 시각(kst), now는 실제 시각
 */
async function courseWeather({lat, lng, from, to, now, fetchImpl = fetch}) {
  if (![lat, lng].every(Number.isFinite) || !(from instanceof Date) || !(to instanceof Date)) return null;
  if (to.getTime() <= from.getTime()) return null;
  const today = startOfDay(toKst(now));
  const lastDay = new Date(today.getTime() + (FORECAST_DAYS - 1) * DAY_MS);
  const lastAirDay = new Date(today.getTime() + (AIR_DAYS - 1) * DAY_MS);
  const startDay = startOfDay(from);
  let endDay = startOfDay(new Date(to.getTime() - 1));
  if (startDay < today || startDay > lastDay) return null;
  if (endDay > lastDay) endDay = lastDay;

  const wantsAir = startDay <= lastAirDay;
  const airEnd = endDay > lastAirDay ? lastAirDay : endDay;
  const [forecast, air] = await Promise.all([
    getJson(forecastUrl(lat, lng, ymd(startDay), ymd(endDay)), fetchImpl),
    wantsAir ? getJson(airUrl(lat, lng, ymd(startDay), ymd(airEnd)), fetchImpl) : Promise.resolve(null),
  ]);
  if (!forecast) return null;
  return summarize(cutHours(parseHours(forecast, air), from, to));
}

module.exports = {
  toKst,
  fromKst,
  ymd,
  startOfDay,
  skyOf,
  isWet,
  isSnowy,
  parseHours,
  cutHours,
  summarize,
  weatherText,
  forecastUrl,
  airUrl,
  courseWeather,
  KST_MS,
  HOUR_MS,
  DAY_MS,
};
