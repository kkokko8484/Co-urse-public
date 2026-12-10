/**
 * 대중교통 길찾기 (2026-12-08). 카카오 대중교통 길찾기(dapi.kakao.com/v2/routing/publictraffic)는
 * 브라우저에서 부르면 CORS로 막혀서 웹 앱만 여기를 거친다 (휴대폰 앱은 바로 부른다).
 *
 * - 가장 빠른 경로 하나만 돌려준다 (앱이 그것만 쓴다). 모양은 카카오 답 그대로({properties, routes:[하나]})를
 *   JSON 글자로 보내서 앱이 휴대폰과 같은 코드로 읽는다 (travel_time_service.dart parseTransit).
 * - 받은 값은 저장하지 않는다. 같은 구간은 10분 동안 메모리에서 답한다 (하루 1,000건을 아끼려고).
 * - 오류는 앱이 쉬는 시간을 정할 수 있게 이유만 돌려준다: quota(하루 한도) · key(키 문제) · busy(너무 잦음).
 */
const TRANSIT_URL = 'https://dapi.kakao.com/v2/routing/publictraffic';
const TIMEOUT_MS = 8000;
const REMEMBER_MS = 10 * 60 * 1000;
// 코스 안 구간은 길어야 수십 km. 이보다 멀면 묻지 않는다.
const MAX_KM = 80;

/** 한국 안 좌표인지 (경도 124~132, 위도 33~39) */
function inKorea(x, y) {
  return x >= 124 && x <= 132 && y >= 33 && y <= 39;
}

/** 두 점 사이 직선거리 (km) */
function straightKm(x1, y1, x2, y2) {
  const rad = Math.PI / 180;
  const dLat = (y2 - y1) * rad;
  const dLng = (x2 - x1) * rad;
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(y1 * rad) * Math.cos(y2 * rad) * Math.sin(dLng / 2) ** 2;
  return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

/** 요청 값 → {startX, startY, endX, endY} (소수 5자리) 또는 null */
function readPoints(data) {
  const p = {};
  for (const key of ['startX', 'startY', 'endX', 'endY']) {
    const raw = data && data[key];
    const value = typeof raw === 'number' ? raw : typeof raw === 'string' && raw.trim() ? Number(raw) : NaN;
    if (!Number.isFinite(value)) return null;
    p[key] = Math.round(value * 1e5) / 1e5;
  }
  if (!inKorea(p.startX, p.startY) || !inKorea(p.endX, p.endY)) return null;
  if (straightKm(p.startX, p.startY, p.endX, p.endY) > MAX_KM) return null;
  return p;
}

/** 카카오 답 → 가장 빠른 경로 하나만 남긴 같은 모양 (경로가 없으면 null) */
function fastestOnly(json) {
  const routes = json && Array.isArray(json.routes) ? json.routes : [];
  let best = null;
  for (const route of routes) {
    const seconds = route && route.properties && route.properties.totalTime;
    if (typeof seconds === 'number' && (best === null || seconds < best.properties.totalTime)) best = route;
  }
  if (best === null) return null;
  const landingURL = json.properties && json.properties.landingURL;
  return {properties: landingURL ? {landingURL} : {}, routes: [best]};
}

/** 카카오 오류 → 이유 (하루 한도를 넘기면 400 + code -10, 12/02 확인) */
function reasonOf(status, body) {
  if (body && body.code === -10) return 'quota';
  if (status === 401 || status === 403) return 'key';
  if (status === 429) return 'busy';
  return 'error';
}

function createRoute({fetchFn = fetch, now = () => Date.now()} = {}) {
  const remembered = new Map();

  /** data: {startX, startY, endX, endY} → {ok:true, json} | {ok:false, reason} */
  async function route(data, {restKey}) {
    const p = readPoints(data);
    if (!p) return {ok: false, reason: 'bad'};
    if (!restKey) return {ok: false, reason: 'no-key'};
    const key = `${p.startX},${p.startY}>${p.endX},${p.endY}`;
    const kept = remembered.get(key);
    if (kept && now() - kept.at < REMEMBER_MS) return kept.value;

    const url = `${TRANSIT_URL}?${new URLSearchParams({
      start_x: String(p.startX),
      start_y: String(p.startY),
      end_x: String(p.endX),
      end_y: String(p.endY),
    })}`;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
    try {
      const res = await fetchFn(url, {headers: {Authorization: `KakaoAK ${restKey}`}, signal: controller.signal});
      let body = null;
      try {
        body = await res.json();
      } catch (_) {
        body = null;
      }
      if (!res.ok) return {ok: false, reason: reasonOf(res.status, body)};
      const trip = fastestOnly(body);
      const value = trip ? {ok: true, json: JSON.stringify(trip)} : {ok: false, reason: 'no-route'};
      if (remembered.size > 500) remembered.clear();
      remembered.set(key, {at: now(), value});
      return value;
    } catch (e) {
      return {ok: false, reason: 'error'};
    } finally {
      clearTimeout(timer);
    }
  }

  return {route};
}

module.exports = {createRoute, readPoints, fastestOnly, reasonOf, MAX_KM};
