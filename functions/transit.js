/**
 * 버스·지하철 실시간 도착 (docs/specs/transport_modes.md 10절, 2026-12-08).
 * 앱의 '타는 법' 창이 타는 곳마다 묻는다. 서울 API가 http만 돼서 앱이 바로 부르지 않고 여기를 거친다.
 *
 * 지하철: 서울 열린데이터광장 '실시간 지하철 도착정보' (realtimeStationArrival, 지하철 인증키 따로)
 *   역 이름으로 묻고 → 노선(subwayId)과 방면(trainLineNm '성수행 - 신촌방면'의 '신촌' = 다음 역)으로 고른다.
 * 버스: 공공데이터포털 '서울특별시_정류소정보조회' (getStationByName → getStationByUid)
 *   정류소 이름으로 고유번호(arsId)들을 찾고 → 그 정류소의 노선(rtNm)과 다음 정류소(nxtStn)로 고른다.
 *   (카카오 길찾기는 정류소 이름·버스 번호만 주고 서울 노선 ID는 안 준다)
 * 서울 밖 버스 (2026-12-09 전국): 공공데이터포털 '국토교통부_(TAGO)_버스정류소정보'·'버스도착정보' (같은 공공데이터포털 키)
 *   앱이 보낸 타는 곳 좌표로 가까운 정류소(도시 코드·정류소 ID)를 찾고 → 그 정류소 도착 목록에서 노선 번호(routeno)로 고른다.
 *   좌표로 가장 가까운 정류소를 고르니 길 건너 반대 방향 정류소를 잡지 않는다.
 * 서울 밖 지하철(부산·대구·대전·광주·인천 도시철도)은 실시간 공개 API가 없어 '도착 정보 없음'으로 두고 앱이 카카오맵 안내를 보여 준다.
 *
 * 받은 값은 저장하지 않는다. 같은 질문은 30초 동안 메모리에서 답한다(무료 하루 1,000건을 아끼려고).
 */
const SUBWAY_URL = 'http://swopenapi.seoul.go.kr/api/subway';
const STATION_URL = 'http://ws.bus.go.kr/api/rest/stationinfo';
const TAGO_STOP_URL = 'http://apis.data.go.kr/1613000/BusSttnInfoInqireService/getCrdntPrxmtSttnList';
const TAGO_ARRIVAL_URL = 'http://apis.data.go.kr/1613000/ArvlInfoInqireService/getSttnAcctoArvlPrearngeInfoList';

/** 앱이 보낸 좌표 값 → 숫자 (없거나 숫자가 아니면 null) */
function coordOf(v) {
  if (v == null || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

/** 서울시 버스 API로 묻는 범위 (이 밖이면 TAGO) */
function inSeoul(x, y) {
  return y >= 37.41 && y <= 37.72 && x >= 126.76 && x <= 127.19;
}
const TIMEOUT_MS = 5000;
const REMEMBER_MS = 30 * 1000;
const MAX_RIDES = 4;

/** 서울 지하철 API subwayId → 노선 이름 (앞뒤 '수도권'·'서울' 빼고 비교) */
const SUBWAY_LINES = {
  1001: ['1호선'], 1002: ['2호선'], 1003: ['3호선'], 1004: ['4호선'], 1005: ['5호선'],
  1006: ['6호선'], 1007: ['7호선'], 1008: ['8호선'], 1009: ['9호선'],
  1032: ['GTX-A', 'GTXA'], 1063: ['경의중앙선', '경의선', '중앙선'], 1065: ['공항철도'],
  1067: ['경춘선'], 1075: ['수인분당선', '분당선', '수인선'], 1077: ['신분당선'],
  1081: ['경강선'], 1092: ['우이신설선', '우이신설경전철'], 1093: ['서해선'],
  1094: ['신림선'],
};

/** 이름 비교용: 괄호 안('충정로(경기대입구)'), 공백·점, '역' 끝 글자를 뺀다 */
function norm(name) {
  return String(name || '').replace(/\(.*?\)/g, '').replace(/[\s.·]/g, '').replace(/역$/, '');
}

/** 정류소 이름이 같다고 볼지: 같거나 한쪽이 다른 쪽으로 시작 ('경복궁역2번출구' ↔ '경복궁역') */
function sameStop(a, b) {
  const x = norm(a);
  const y = norm(b);
  if (!x || !y) return false;
  return x === y || (Math.min(x.length, y.length) >= 2 && (x.startsWith(y) || y.startsWith(x)));
}

/** 카카오 노선 이름('수도권 2호선', '2호선', '경의중앙') → subwayId 목록 */
function subwayIdsOf(line) {
  const raw = norm(line);
  // 다른 도시 지하철('부산 1호선', '대구 3호선', '인천1호선')은 서울 API에 없다.
  // 예전에는 앞 도시 이름만 떼고 비교해서 부산 1호선이 서울 1호선(1001)으로 잡혔다 (2026-12-09).
  if (/^(부산|대구|대전|광주|인천|김해|의정부|용인)(\d|도시철도|지하철|경전철)/.test(raw)) return [];
  const n = raw.replace(/^(수도권|서울)/, '').replace(/^(\d)$/, '$1호선');
  const entries = Object.entries(SUBWAY_LINES);
  // '신분당선'이 '분당선'으로 끝나도 같은 이름이 있으면 그것만
  const exact = entries.filter(([, names]) => names.some((x) => n === x || n === x.replace(/선$/, '')));
  if (exact.length > 0) return exact.map(([id]) => id);
  return entries.filter(([, names]) => names.some((x) => n.endsWith(x))).map(([id]) => id);
}

/** 지하철 역 이름을 서울 API 이름으로 ('서울역' → '서울', '총신대입구(이수)' → '총신대입구') */
function subwayStationName(name) {
  const s = String(name || '').replace(/\(.*\)$/, '').trim();
  return s.endsWith('역') && s.length > 2 ? s.slice(0, -1) : s;
}

/** 초 → '3분 후' / '곧 도착' */
function inMinutes(seconds) {
  if (!(seconds > 0)) return null;
  if (seconds < 60) return '곧 도착';
  return `${Math.floor(seconds / 60)}분 후`;
}

/**
 * 지하철 답 → 이 노선·이 방면 열차 두 대까지.
 * arvlMsg2 예: '전역 도착', '[3]번째 전역 (신촌)', '4분 30초 후 (홍대입구)', '당역 도착', '합정 진입'
 */
function pickSubway(json, {line, next}) {
  const list = json && Array.isArray(json.realtimeArrivalList) ? json.realtimeArrivalList : [];
  const ids = subwayIdsOf(line);
  const want = norm(next);
  const matched = list.filter((a) => {
    if (ids.length > 0 && !ids.includes(String(a.subwayId))) return false;
    if (!want) return true;
    // '성수행 - 신촌방면' → '신촌'
    const toward = String(a.trainLineNm || '').split('-').pop().replace(/방면.*$/, '');
    return norm(toward) === want;
  });
  matched.sort((a, b) => Number(a.ordkey || 0) - Number(b.ordkey || 0) || Number(a.barvlDt || 0) - Number(b.barvlDt || 0));
  return matched.slice(0, 2).map((a) => {
    const sec = Number(a.barvlDt || 0);
    const msg = String(a.arvlMsg2 || '').replace(/\s*\(.*?\)\s*/g, ' ').replace(/^\[(\d+)\]번째 전역/, '$1정거장 전').trim();
    const where = (String(a.trainLineNm || '').split('-')[0] || '').trim(); // '성수행'
    return {text: inMinutes(sec) || msg || '도착 정보 없음', sub: [where, a.btrainSttus === '급행' ? '급행' : ''].filter(Boolean).join(' · ')};
  });
}

/**
 * 버스 도착 메시지 → 짧게.
 * '3분12초후[2번째 전]' → {text:'3분 후', sub:'2정거장 전'} · '곧 도착' · '운행종료' · '출발대기'
 */
function busArrival(msg) {
  const m = String(msg || '').trim();
  if (!m) return null;
  const t = /^(?:(\d+)분)?(?:(\d+)초)?후\[(\d+)번째 전\]/.exec(m);
  if (t) {
    const min = Number(t[1] || 0);
    return {text: min > 0 ? `${min}분 후` : '곧 도착', sub: `${t[3]}정거장 전`};
  }
  if (m.includes('곧 도착')) return {text: '곧 도착', sub: ''};
  return {text: m.replace(/\[.*?\]/g, '').trim(), sub: ''};
}

/** 정류소 답(getStationByUid) 목록에서 이 버스·이 방향 하나 */
function pickBus(items, {line, next}) {
  const wantLine = norm(line);
  const sameLine = items.filter((i) => norm(i.rtNm) === wantLine);
  const best = next ? sameLine.find((i) => sameStop(i.nxtStn, next)) : sameLine[0];
  if (!best) return null;
  const list = [busArrival(best.arrmsg1), busArrival(best.arrmsg2)].filter(Boolean);
  // '운행종료'·'출발대기'가 두 번 오면 한 번만
  if (list.length === 2 && !list[0].sub && list[0].text === list[1].text) list.pop();
  return list;
}

/** TAGO 답의 item 목록 (하나면 객체로 오는 경우도 있다) */
function tagoItems(json) {
  const items = json && json.response && json.response.body && json.response.body.items;
  const list = items && items.item;
  if (!list) return [];
  return Array.isArray(list) ? list : [list];
}

/** 두 점 사이 대략 거리(m) */
function metersBetween(x1, y1, x2, y2) {
  const dy = (y2 - y1) * 111000;
  const dx = (x2 - x1) * 111000 * Math.cos(((y1 + y2) / 2) * Math.PI / 180);
  return Math.sqrt(dx * dx + dy * dy);
}

/** TAGO 근처 정류소 목록에서 타는 곳: 이름이 같은 곳 중 가장 가까운 곳 (없으면 50m 안 가장 가까운 곳) */
function pickTagoStop(stops, {from, x, y}) {
  const withDistance = stops
    .filter((s) => s.citycode != null && s.nodeid)
    .map((s) => ({s, m: metersBetween(x, y, Number(s.gpslong), Number(s.gpslati))}))
    .sort((a, b) => a.m - b.m);
  const named = withDistance.find((w) => sameStop(w.s.nodenm, from));
  if (named) return named.s;
  return withDistance.length > 0 && withDistance[0].m <= 50 ? withDistance[0].s : null;
}

/** TAGO 도착 목록 → 이 노선 두 대까지 ('3분 후 · 2정거장 전') */
function pickTagoBus(items, {line}) {
  const want = norm(line);
  return items
    .filter((i) => norm(i.routeno) === want)
    .sort((a, b) => Number(a.arrtime || 0) - Number(b.arrtime || 0))
    .slice(0, 2)
    .map((i) => ({
      text: inMinutes(Number(i.arrtime || 0)) || '곧 도착',
      sub: Number(i.arrprevstationcnt) > 0 ? `${Number(i.arrprevstationcnt)}정거장 전` : '',
    }));
}

/** 서울 버스 API 답의 itemList (하나면 객체로 오는 경우도 있다) */
function itemsOf(json) {
  const body = json && json.msgBody;
  const list = body && body.itemList;
  if (!list) return [];
  return Array.isArray(list) ? list : [list];
}

function createTransit({fetchFn = fetch, now = () => Date.now()} = {}) {
  const remembered = new Map();

  async function getJson(url) {
    const kept = remembered.get(url);
    if (kept && now() - kept.at < REMEMBER_MS) return kept.value;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
    try {
      const res = await fetchFn(url, {signal: controller.signal});
      if (!res.ok) {
        // 공공데이터포털은 키 문제를 403 + errMsg로 알려 준다 (예: SERVICE_KEY_IS_NOT_REGISTERED_ERROR, 2026-12-09)
        let msg = '';
        try {
          const body = await res.json();
          const head = body && body.OpenAPI_ServiceResponse && body.OpenAPI_ServiceResponse.cmmMsgHeader;
          msg = head && head.errMsg ? ` ${head.errMsg}` : '';
        } catch (_) { /* 본문이 JSON이 아니면 상태 코드만 */ }
        throw new Error(`HTTP ${res.status}${msg}`);
      }
      const value = await res.json();
      if (remembered.size > 500) remembered.clear();
      remembered.set(url, {at: now(), value});
      return value;
    } finally {
      clearTimeout(timer);
    }
  }

  async function subway(ride, key) {
    // 다른 도시 노선이면 서울 API에 묻지 않는다 (같은 이름 역의 서울 열차를 잘못 보여 주지 않게)
    if (ride.line && subwayIdsOf(ride.line).length === 0) return {ok: false, reason: 'other-city'};
    const name = subwayStationName(ride.from);
    const url = `${SUBWAY_URL}/${encodeURIComponent(key)}/json/realtimeStationArrival/0/30/${encodeURIComponent(name)}`;
    const json = await getJson(url);
    const err = json && (json.errorMessage || json);
    if (err && err.code && err.code !== 'INFO-000') return {ok: false, reason: String(err.code)};
    const arrivals = pickSubway(json, ride);
    return arrivals.length > 0 ? {ok: true, arrivals} : {ok: false, reason: 'no-match'};
  }

  /** 서울 밖 버스: 좌표로 정류소를 찾고 그 정류소 도착 목록에서 고른다 */
  async function busNationwide(ride, key) {
    const q = (url, params) => `${url}?serviceKey=${encodeURIComponent(key)}&_type=json&${new URLSearchParams(params)}`;
    const stops = tagoItems(await getJson(q(TAGO_STOP_URL, {gpsLati: ride.y.toFixed(6), gpsLong: ride.x.toFixed(6), numOfRows: 20, pageNo: 1})));
    const stop = pickTagoStop(stops, ride);
    if (!stop) return {ok: false, reason: 'no-stop'};
    const items = tagoItems(await getJson(q(TAGO_ARRIVAL_URL, {cityCode: stop.citycode, nodeId: stop.nodeid, numOfRows: 100, pageNo: 1})));
    const arrivals = pickTagoBus(items, ride);
    return arrivals.length > 0 ? {ok: true, arrivals} : {ok: false, reason: 'no-match'};
  }

  async function bus(ride, key, tagoKey) {
    // 서울 밖은 TAGO 전용 키(다른 계정에서 활용신청, 2026-12-09)가 있으면 그 키로 묻는다
    if (ride.x != null && ride.y != null && !inSeoul(ride.x, ride.y)) return busNationwide(ride, tagoKey || key);
    const q = (op, params) => `${STATION_URL}/${op}?serviceKey=${encodeURIComponent(key)}&resultType=json&${new URLSearchParams(params)}`;
    const found = itemsOf(await getJson(q('getStationByName', {stSrch: ride.from})));
    const want = norm(ride.from);
    let stops = found.filter((s) => norm(s.stNm) === want);
    if (stops.length === 0) stops = found.filter((s) => sameStop(s.stNm, ride.from));
    for (const stop of stops.slice(0, 4)) {
      if (!stop.arsId || stop.arsId === '0') continue;
      const arrivals = pickBus(itemsOf(await getJson(q('getStationByUid', {arsId: stop.arsId}))), ride);
      if (arrivals && arrivals.length > 0) return {ok: true, arrivals};
    }
    return {ok: false, reason: found.length === 0 ? 'no-stop' : 'no-match'};
  }

  /**
   * rides: [{kind:'SUBWAY'|'BUS', line, from, next}] → 같은 차례로 [{ok, arrivals:[{text, sub}]} | {ok:false, reason}]
   */
  async function arrivals(rides, {subwayKey, busKey, tagoKey}) {
    const list = (Array.isArray(rides) ? rides : []).slice(0, MAX_RIDES);
    return Promise.all(list.map(async (r) => {
      const ride = {
        kind: String((r && r.kind) || ''),
        line: String((r && r.line) || '').slice(0, 30),
        from: String((r && r.from) || '').slice(0, 40),
        next: String((r && r.next) || '').slice(0, 40),
        // 타는 곳 좌표 (서울 밖 버스를 찾을 때, 2026-12-09). 없거나 이상하면 null
        x: coordOf(r && r.x),
        y: coordOf(r && r.y),
      };
      if (!ride.from) return {ok: false, reason: 'no-stop'};
      try {
        if (ride.kind === 'SUBWAY') return subwayKey ? await subway(ride, subwayKey) : {ok: false, reason: 'no-key'};
        if (ride.kind === 'BUS') return (busKey || tagoKey) ? await bus(ride, busKey, tagoKey) : {ok: false, reason: 'no-key'};
        return {ok: false, reason: 'kind'};
      } catch (e) {
        // detail: 무엇이 틀렸는지 (키 값은 넣지 않는다: 상태 코드·공공데이터 오류 이름만)
        const detail = String((e && e.message) || '').replace(/serviceKey=[^&\s]*/gi, '').slice(0, 80);
        return {ok: false, reason: 'error', detail};
      }
    }));
  }

  return {arrivals};
}

/**
 * 비밀값으로 넣은 인증키 다듬기: 앞뒤 공백을 빼고, 붙여 넣기가 여러 번 들어가
 * 같은 키가 이어 붙었으면 한 번만 남긴다 (2026-12-09 TAGO 키가 6번 붙어 저장된 일).
 */
function cleanKey(raw) {
  const key = String(raw || '').trim();
  for (let size = 16; size <= key.length / 2; size++) {
    if (key.length % size !== 0) continue;
    const unit = key.slice(0, size);
    if (unit.repeat(key.length / size) === key) return unit;
  }
  return key;
}

module.exports = {cleanKey, createTransit, pickSubway, pickBus, busArrival, subwayIdsOf, subwayStationName, norm, MAX_RIDES, pickTagoStop, pickTagoBus, inSeoul};
