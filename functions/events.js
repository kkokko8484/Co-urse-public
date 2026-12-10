/**
 * 홈 '이번 주 근처 행사' 모으기 (docs/specs/home_events.md)
 * 매일 새벽 서버 함수(index.js nearbyEventsDaily)가 공공데이터에서 이번 주에 열리는 행사를 모아
 * Firestore nearby_events에 지도 칸(약 10km)별로 저장한다. 앱은 홈 위치 주변 칸만 읽는다.
 * - 한국관광공사 TourAPI 행사정보조회 (전국 축제·공연·행사)
 * - 서울시 문화행사 정보 culturalEventInfo (서울 전시·공연·축제)
 * 여기는 서버 밖과 상관없는 부분(주소 만들기, 응답 읽기, 거르기, 칸 나누기)과 가져오기만 둔다.
 */

const DAY = 24 * 60 * 60 * 1000;

// ── 날짜 (한국 날짜 'YYYY-MM-DD' 글자로 비교한다) ──

/** 지금 한국 날짜 'YYYY-MM-DD' */
function kstDate(now = new Date()) {
  return new Date(now.getTime() + 9 * 60 * 60 * 1000).toISOString().slice(0, 10);
}

/** 'YYYY-MM-DD' + n일 */
function addDays(date, n) {
  return new Date(Date.parse(`${date}T00:00:00Z`) + n * DAY).toISOString().slice(0, 10);
}

/** 'YYYYMMDD' 또는 'YYYY-MM-DD ...' → 'YYYY-MM-DD' (못 읽으면 '') */
function toDate(text) {
  const s = String(text || '').trim();
  let m = s.match(/^(\d{4})(\d{2})(\d{2})/);
  if (m) return `${m[1]}-${m[2]}-${m[3]}`;
  m = s.match(/^(\d{4})-(\d{2})-(\d{2})/);
  return m ? `${m[1]}-${m[2]}-${m[3]}` : '';
}

// ── 공통 ──

function clean(text) {
  return String(text || '').replace(/\s+/g, ' ').trim();
}

/** http 사진 주소는 앱(안드로이드)에서 막히므로 https로 */
function httpsUrl(url) {
  const u = clean(url);
  return u.startsWith('http://') ? `https://${u.slice(7)}` : u;
}

/** 한국 안의 좌표인지 (좌표가 비거나 0이면 지도에 못 놓는다) */
function inKorea(lat, lng) {
  return lat > 33 && lat < 39 && lng > 124 && lng < 132;
}

function num(value) {
  const n = Number(value);
  return Number.isFinite(n) ? n : NaN;
}

/** 받은 글자가 JSON이 아니면(공공데이터포털은 키 오류를 XML로 준다) 앞부분을 담아 실패 */
async function getJson(url, fetchFn) {
  const res = await fetchFn(url);
  const text = await res.text();
  if (!res.ok || text.trim().startsWith('<')) {
    throw new Error(`응답 ${res.status}: ${text.replace(/\s+/g, ' ').slice(0, 200)}`);
  }
  return JSON.parse(text);
}

// ── 한국관광공사 TourAPI (KorService2 행사정보조회) ──

const TOUR_URL = 'https://apis.data.go.kr/B551011/KorService2/searchFestival2';

/**
 * 공공데이터포털 인증키는 '인코딩'(이미 %가 들어 있음)과 '디코딩' 두 가지를 준다.
 * 어느 쪽을 넣어도 한 번만 인코딩되게 한다.
 */
function encodeServiceKey(key) {
  const k = clean(key);
  return k.includes('%') ? k : encodeURIComponent(k);
}

/**
 * [eventStartDate] 이후 행사 목록 한 쪽. 사진이 있는 행사만 (arrange=Q: 수정일순 + 대표이미지 필수).
 * (areaCode·cat은 v2에서 쓰지 않는다. 지역 필터 없이 전국을 받아 거리는 앱에서 본다)
 */
function tourUrl(key, {eventStartDate, pageNo, numOfRows}) {
  return `${TOUR_URL}?serviceKey=${encodeServiceKey(key)}&MobileOS=ETC&MobileApp=Course` +
    `&_type=json&arrange=Q&eventStartDate=${eventStartDate}&numOfRows=${numOfRows}&pageNo=${pageNo}`;
}

/** TourAPI 응답 → {items, totalCount}. 결과가 없으면 items가 ''로, 하나면 배열이 아닌 객체로 온다. */
function tourBody(json) {
  const response = json && json.response;
  const header = (response && response.header) || {};
  if (header.resultCode !== '0000' && header.resultCode !== '00') {
    throw new Error(`TourAPI ${header.resultCode || '?'} ${header.resultMsg || ''}`.trim());
  }
  const body = response.body || {};
  let items = body.items && body.items.item;
  if (!items) items = [];
  if (!Array.isArray(items)) items = [items];
  return {items, totalCount: Number(body.totalCount) || 0};
}

/** 분류체계(lclsSystm2) 또는 옛 분류(cat2)로 종류 이름 */
function tourKind(item) {
  const sys = String(item.lclsSystm2 || '');
  if (sys === 'EV01') return '축제';
  if (sys === 'EV02') return '공연';
  if (sys === 'EV03') return '행사';
  if (item.cat2 === 'A0207') return '축제';
  if (item.cat2 === 'A0208') return '공연·행사';
  return '축제';
}

/** "서울특별시 종로구 사직로 161" → "서울 종로구" */
function shortArea(address) {
  const parts = clean(address).split(' ');
  if (parts.length === 0 || !parts[0]) return '';
  const city = parts[0]
    .replace(/특별자치시|특별자치도|특별시|광역시/, '')
    .replace(/^(충청|전라|경상)(남|북)도$/, (_, a, b) => ({충청: '충', 전라: '전', 경상: '경'}[a] + b))
    .replace(/도$/, '');
  return [city, parts[1] || ''].join(' ').trim();
}

function normalizeTour(item) {
  const lat = num(item.mapy);
  const lng = num(item.mapx);
  return {
    id: `tour_${item.contentid}`,
    src: 'tour',
    title: clean(item.title),
    kind: tourKind(item),
    place: '',
    addr: clean([item.addr1, item.addr2].filter(Boolean).join(' ')),
    area: shortArea(item.addr1),
    start: toDate(item.eventstartdate),
    end: toDate(item.eventenddate),
    time: '',
    fee: '',
    free: null,
    img: httpsUrl(item.firstimage || item.firstimage2),
    link: '',
    lat,
    lng,
  };
}

async function fetchTour(key, today, fetchFn, {maxPages = 6, pageSize = 500} = {}) {
  // 시작일 기준인지 기간 기준인지 문서에 없어서, 두 달 전부터 받아 이번 주에 걸친 것만 남긴다.
  const eventStartDate = addDays(today, -60).replace(/-/g, '');
  const items = [];
  let total = Infinity;
  for (let pageNo = 1; pageNo <= maxPages && items.length < total; pageNo++) {
    const body = tourBody(await getJson(tourUrl(key, {eventStartDate, pageNo, numOfRows: pageSize}), fetchFn));
    total = body.totalCount;
    if (body.items.length === 0) break;
    items.push(...body.items);
  }
  return items;
}

// ── 서울시 문화행사 정보 (culturalEventInfo) ──
// HTTP만 된다 (HTTPS 연결 실패, 2026-11-17 확인). 서버에서만 부른다.
// 한 번에 1,000건까지. 목록은 행사 날짜가 늦은 것부터 온다.

function seoulUrl(key, from, to) {
  return `http://openapi.seoul.go.kr:8088/${encodeURIComponent(clean(key))}/json/culturalEventInfo/${from}/${to}/`;
}

/** 분류(CODENAME) → 종류 이름. 교육/체험(수강 신청형)은 코스에 넣기 어려워 뺀다(null). */
function seoulKind(codename) {
  const c = clean(codename);
  if (c === '교육/체험') return null;
  if (c === '전시/미술') return '전시';
  if (c.startsWith('축제')) return '축제';
  if (c === '영화') return '영화';
  if (['클래식', '콘서트', '뮤지컬/오페라', '연극', '무용', '국악', '독주/독창회'].includes(c)) return '공연';
  return '행사';
}

function normalizeSeoul(row) {
  const kind = seoulKind(row.CODENAME);
  if (!kind) return null;
  let lat = num(row.LAT);
  let lng = num(row.LOT);
  // LAT=위도(37), LOT=경도(127)로 온다. 혹시 바뀌어 오면 바로잡는다.
  if (lat > 100 && lng < 100) [lat, lng] = [lng, lat];
  const link = clean(row.HMPG_ADDR) || clean(row.ORG_LINK);
  const code = (link.match(/cultcode=(\d+)/) || [])[1];
  const start = toDate(row.STRTDATE) || toDate(row.DATE);
  const free = clean(row.IS_FREE) === '무료' ? true : clean(row.IS_FREE) === '유료' ? false : null;
  return {
    id: `seoul_${code || `${clean(row.TITLE)}_${start}`.replace(/[^0-9A-Za-z가-힣]/g, '').slice(0, 60)}`,
    src: 'seoul',
    title: clean(row.TITLE),
    kind,
    place: clean(row.PLACE),
    addr: clean(row.GUNAME) ? `서울 ${clean(row.GUNAME)}` : '서울',
    area: clean(row.GUNAME) ? `서울 ${clean(row.GUNAME)}` : '서울',
    start,
    end: toDate(row.END_DATE) || start,
    time: clean(row.PRO_TIME),
    fee: free === true ? '무료' : clean(row.USE_FEE),
    free,
    img: httpsUrl(row.MAIN_IMG),
    link: httpsUrl(link),
    lat,
    lng,
  };
}

async function fetchSeoul(key, today, fetchFn, {maxPages = 12, pageSize = 1000} = {}) {
  // 날짜가 늦은 것부터 오므로, 한 쪽이 통째로 반년 전에 시작한 행사면 그만 받는다.
  const cutoff = addDays(today, -180);
  const rows = [];
  for (let page = 0; page < maxPages; page++) {
    const from = page * pageSize + 1;
    const to = from + pageSize - 1;
    const json = await getJson(seoulUrl(key, from, to), fetchFn);
    const info = json.culturalEventInfo;
    if (!info) {
      const result = json.RESULT || {};
      if (result.CODE === 'INFO-200') break; // 해당하는 데이터가 없습니다
      throw new Error(`서울 ${result.CODE || '?'} ${result.MESSAGE || ''}`.trim());
    }
    const list = info.row || [];
    rows.push(...list);
    if (list.length < pageSize || to >= Number(info.list_total_count)) break;
    if (list.every((r) => (toDate(r.STRTDATE) || '9999') < cutoff)) break;
  }
  return rows;
}

// ── 거르기·합치기·칸 나누기 ──

/** 이번 주(오늘 ~ 6일 뒤)에 하루라도 열리는 행사인지 */
function overlapsWeek(event, today, weekEnd) {
  return Boolean(event.start) && event.start <= weekEnd && (event.end || event.start) >= today;
}

function usable(event) {
  return Boolean(event && event.title && event.start && inKorea(event.lat, event.lng));
}

function meters(a, b) {
  const rad = (d) => (d * Math.PI) / 180;
  const dLat = rad(b.lat - a.lat);
  const dLng = rad(b.lng - a.lng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLng / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.sqrt(h));
}

/**
 * 두 출처에 같은 행사가 있으면(이름이 같고 1km 안) 하나만 남긴다.
 * 서울 쪽을 남긴다 (장소 이름·요금·상세 링크가 있다).
 */
function dedupe(events) {
  const key = (e) => e.title.replace(/[^0-9A-Za-z가-힣]/g, '').toLowerCase();
  const kept = [];
  for (const e of events) {
    const same = kept.findIndex((k) => key(k) === key(e) && meters(k, e) < 1000);
    if (same < 0) {
      kept.push(e);
    } else if (kept[same].src !== 'seoul' && e.src === 'seoul') {
      kept[same] = e;
    }
  }
  return kept;
}

/** 지도 칸 id (위도·경도 0.1도 = 약 11km × 9km). 앱(nearby_event_service.dart)과 같은 계산. */
function cellId(lat, lng) {
  return `c${Math.floor(lat * 10)}_${Math.floor(lng * 10)}`;
}

/** 칸마다 묶는다. 한 칸이 너무 크지 않게(문서 1MB 제한) 사진 있는 것·곧 끝나는 것부터 [perCell]개. */
function groupByCell(events, perCell = 300) {
  const cells = new Map();
  for (const e of events) {
    const id = cellId(e.lat, e.lng);
    if (!cells.has(id)) cells.set(id, []);
    cells.get(id).push(e);
  }
  for (const [id, list] of cells) {
    list.sort((a, b) => (b.img ? 1 : 0) - (a.img ? 1 : 0) || a.end.localeCompare(b.end));
    cells.set(id, list.slice(0, perCell));
  }
  return cells;
}

/** 키가 비었거나 'none'이면 그 출처는 건너뛴다 (한쪽 키만 받았을 때) */
function hasKey(key) {
  const k = clean(key);
  return k.length > 0 && k.toLowerCase() !== 'none';
}

/**
 * 두 출처에서 이번 주 행사를 모은다. 한 출처가 실패해도 다른 출처로 계속하고, 실패 이유는 errors에 담는다.
 */
async function collectEvents({tourKey, seoulKey, now = new Date(), fetchFn = fetch}) {
  const today = kstDate(now);
  const weekEnd = addDays(today, 6);
  const errors = [];
  const counts = {tour: 0, seoul: 0};
  const all = [];

  if (hasKey(tourKey)) {
    try {
      const items = (await fetchTour(tourKey, today, fetchFn)).map(normalizeTour);
      counts.tour = items.length;
      all.push(...items);
    } catch (e) {
      errors.push(`TourAPI: ${e.message}`);
    }
  }
  if (hasKey(seoulKey)) {
    try {
      const rows = (await fetchSeoul(seoulKey, today, fetchFn)).map(normalizeSeoul).filter(Boolean);
      counts.seoul = rows.length;
      all.push(...rows);
    } catch (e) {
      errors.push(`서울: ${e.message}`);
    }
  }

  const events = dedupe(all.filter((e) => usable(e) && overlapsWeek(e, today, weekEnd)));
  return {today, weekEnd, events, errors, counts};
}

module.exports = {
  kstDate,
  addDays,
  toDate,
  httpsUrl,
  encodeServiceKey,
  tourUrl,
  tourBody,
  tourKind,
  shortArea,
  normalizeTour,
  fetchTour,
  seoulUrl,
  seoulKind,
  normalizeSeoul,
  fetchSeoul,
  overlapsWeek,
  usable,
  dedupe,
  cellId,
  groupByCell,
  hasKey,
  collectEvents,
};
