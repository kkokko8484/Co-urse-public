/**
 * 카카오맵 영업시간·사진 (2026-12-10). Google에 영업시간이 없는 가게를 코스에 넣을 때
 * 카카오맵 장소 화면이 쓰는 답(place-api.map.kakao.com/places/panel3/{id})에서 요일별 영업시간과 사진 한 장을 읽는다.
 * 사용자 지적: 밤 9시 코스에 오후 7시에 닫는 김밥집(연희김밥)이 '영업시간 확인'으로 들어갔다.
 *
 * - 브라우저에서는 CORS로 막혀서 앱(웹·휴대폰 모두)이 여기를 거친다.
 * - 받은 값은 저장하지 않는다. 같은 가게는 30분 동안 메모리에서 답한다.
 * - 답 모양: {places: {id: {periods: [[여는 요일, 여는 분, 닫는 요일, 닫는 분] ...] | null, photo: 'https://...' | ''}}}
 *   요일은 Google과 같게 일=0 … 토=6. 24시간 영업은 [요일, 0, null, null]. 쉬는 날은 빠진다.
 *   영업시간 정보가 없으면 periods는 null.
 */
const PANEL_URL = 'https://place-api.map.kakao.com/places/panel3/';
const TIMEOUT_MS = 6000;
const REMEMBER_MS = 30 * 60 * 1000;
const MAX_IDS = 12;
const MAX_REMEMBERED = 2000;
const DAYS = '일월화수목금토';

/** "09:00" → 540, 못 읽으면 null */
function minutesOf(text) {
  const m = /^(\d{1,2}):(\d{2})$/.exec(String(text || '').trim());
  if (!m) return null;
  return Number(m[1]) * 60 + Number(m[2]);
}

/** 카카오 open_hours → Google 모양 periods (없으면 null) */
function periodsOf(openHours) {
  const weeks = openHours && openHours.week_from_today && openHours.week_from_today.week_periods;
  if (!Array.isArray(weeks)) return null;
  const out = [];
  let seen = false;
  for (const week of weeks) {
    for (const day of (week && week.days) || []) {
      const dow = DAYS.indexOf(String(day.day_of_the_week_desc || '').trim().charAt(0));
      if (dow < 0) continue;
      seen = true;
      const text = day.on_days && day.on_days.start_end_time_desc;
      if (!text) continue; // 쉬는 날
      if (/24\s*시간/.test(text)) {
        // 그날 하루 종일 (닫는 시각 없는 구간은 앱이 '매일 24시간'으로 읽어서 날마다 따로 준다, 2026-12-10 점검)
        out.push([dow, 0, (dow + 1) % 7, 0]);
        continue;
      }
      // "09:00 ~ 19:00" (여러 구간이면 쉼표 등으로 이어질 수 있다)
      for (const part of String(text).split(/[,/]/)) {
        const [a, b] = part.split('~');
        const open = minutesOf(a);
        let close = minutesOf(b);
        if (open == null || close == null) continue;
        let closeDay = dow;
        if (close <= open) closeDay = (dow + 1) % 7; // 자정을 넘겨 닫음
        if (close === 24 * 60) {
          close = 0;
          closeDay = (dow + 1) % 7;
        }
        out.push([dow, open, closeDay, close]);
      }
    }
  }
  return seen ? out : null;
}

/** 사진 한 장 (가게가 올린 것 → 메뉴·후기 순서 그대로 첫 장), 없으면 '' */
function photoOf(json) {
  const list = json && json.photos && json.photos.photos;
  const first = Array.isArray(list) ? list.find((p) => p && p.url) : null;
  if (!first) return '';
  return String(first.url).replace(/^http:\/\//, 'https://');
}

/** https로, 없으면 '' */
function https(url) {
  return url ? String(url).replace(/^http:\/\//, 'https://') : '';
}

/** 사진 여러 장 (최대 [max]) */
function photosOf(json, max = 6) {
  const list = json && json.photos && json.photos.photos;
  if (!Array.isArray(list)) return [];
  return list.filter((p) => p && p.url).slice(0, max).map((p) => https(p.url));
}

/** 카카오맵 리뷰: 평점·리뷰 수·장점 투표(많은 순) */
function reviewOf(json) {
  const r = json && json.kakaomap_review;
  const set = r && r.score_set;
  if (!set) return {rating: null, reviews: 0, strengths: []};
  const names = {};
  for (const d of r.strength_description || []) names[d.id] = d.name;
  const strengths = (set.strength_counts || [])
    .filter((s) => names[s.id] && s.count > 0)
    .sort((a, b) => b.count - a.count)
    .map((s) => ({name: names[s.id], count: s.count}));
  return {
    rating: typeof set.average_score === 'number' ? set.average_score : null,
    reviews: Number(set.review_count) || 0,
    strengths,
  };
}

/** 시설·좌석·AI 요약 안내·분위기·방문 목적·동반인·태그 */
function infoOf(json) {
  const add = (json && json.place_add_info) || {};
  const f = add.facilities || {};
  const facilities = {};
  for (const [key, name] of [['is_parking', 'parking'], ['is_pet', 'pet'], ['is_fordisabled', 'disabled']]) {
    if (typeof f[key] === 'boolean') facilities[name] = f[key];
  }
  const icons = [
    ...((add.store_facility_icons || []).map((i) => i && i.text)),
    ...(((add.ai_mate && add.ai_mate.store_facility_icons) || []).map((i) => i && i.text)),
  ].filter(Boolean);
  const notes = ((add.ai_mate && add.ai_mate.store_infos) || [])
    .filter((i) => i && i.title && i.summary)
    .map((i) => ({title: String(i.title), text: String(i.summary)}));
  const sheets = (json && json.ai_mate && json.ai_mate.bottom_sheet && json.ai_mate.bottom_sheet.sheets) || [];
  const seats = [];
  for (const sheet of sheets) {
    for (const item of sheet.list || []) {
      if (item && item.title === '좌석 옵션') seats.push(...(item.keywords || []));
    }
  }
  const words = {};
  for (const b of (json && json.ai_mate && json.ai_mate.blog_summaries) || []) {
    if (b && b.title) words[b.title] = (b.keywords || []).map(String);
  }
  const ai = json && json.ai_mate && json.ai_mate.bottom_sheet;
  return {
    facilities,
    icons: [...new Set(icons.map(String))],
    notes,
    seats: [...new Set(seats.map(String))],
    moods: words['분위기'] || [],
    purposes: words['방문 목적'] || [],
    companions: words['동반인'] || [],
    tags: (add.tags || []).map(String).slice(0, 15),
    aiSummary: ai && ai.summary ? String(ai.summary) : '',
  };
}

/** 메뉴 (이름·가격, 최대 [max]) */
function menuOf(json, max = 12) {
  const items = json && json.menu && json.menu.menus && json.menu.menus.items;
  if (!Array.isArray(items)) return [];
  return items
    .filter((m) => m && m.name)
    .slice(0, max)
    .map((m) => ({name: String(m.name), price: typeof m.price === 'number' && m.price > 0 ? m.price : null}));
}

/** 요일·시간별 방문자 수 (일=0 … 토=6, 24칸, 모르면 -1). 없으면 null */
function visitorsOf(json) {
  const v = json && json.visitor;
  if (!v) return null;
  const keys = ['sunday_uv', 'monday_uv', 'tuesday_uv', 'wednesday_uv', 'thursday_uv', 'friday_uv', 'saturday_uv'];
  if (!keys.every((k) => Array.isArray(v[k]))) return null;
  return keys.map((k) => v[k].slice(0, 24).map((n) => (typeof n === 'number' ? n : -1)));
}

/** 가까운 지하철역 출구 */
function subwayOf(json) {
  const s = json && json.find_way && json.find_way.subway;
  if (!s || !s.station_simple_name) return null;
  return {station: String(s.station_simple_name), exit: s.exit_num ? String(s.exit_num) : '', minutes: Number(s.to_exit_minute) || null};
}

function contactOf(json) {
  const s = (json && json.summary) || {};
  const phone = ((s.phone_numbers || [])[0] || {}).tel || '';
  const home = (s.homepages || [])[0] || '';
  return {phone: String(phone), homepage: String(home)};
}

/** panel3 답 하나 → 앱에 보낼 모양 */
function placeOf(json) {
  return {
    periods: periodsOf(json.open_hours),
    photo: photoOf(json),
    photos: photosOf(json),
    ...reviewOf(json),
    ...infoOf(json),
    menu: menuOf(json),
    visitors: visitorsOf(json),
    subway: subwayOf(json),
    ...contactOf(json),
  };
}

function createKakaoHours({fetchImpl = fetch, now = () => Date.now()} = {}) {
  const memory = new Map();

  async function one(id) {
    const hit = memory.get(id);
    if (hit && now() - hit.at < REMEMBER_MS) return hit.value;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
    try {
      const res = await fetchImpl(PANEL_URL + id, {
        headers: {'User-Agent': 'Mozilla/5.0', 'Referer': 'https://place.map.kakao.com/', 'pf': 'web'},
        signal: controller.signal,
      });
      if (!res.ok) return null;
      const json = await res.json();
      const value = placeOf(json);
      memory.set(id, {at: now(), value});
      // 기억이 끝없이 늘지 않게: 오래된 것부터 지운다 (2026-12-10 점검)
      if (memory.size > MAX_REMEMBERED) {
        for (const [key, entry] of memory) {
          if (memory.size <= MAX_REMEMBERED && now() - entry.at < REMEMBER_MS) break;
          memory.delete(key);
        }
      }
      return value;
    } catch (_) {
      return null;
    } finally {
      clearTimeout(timer);
    }
  }

  async function places(data) {
    const ids = Array.isArray(data && data.ids) ?
      [...new Set(data.ids.map((v) => String(v).trim()).filter((v) => /^\d{1,15}$/.test(v)))].slice(0, MAX_IDS) :
      [];
    const values = await Promise.all(ids.map(one));
    const out = {};
    ids.forEach((id, i) => {
      if (values[i]) out[id] = values[i];
    });
    return {places: out};
  }

  return {places};
}

/**
 * 1분 창 호출 수 제한 (함수 인스턴스 하나 안에서). [key]마다 1분에 [perMinuteUser]·[perMinuteAnon]번까지.
 * 기억은 최대 5,000개, 넘으면 오래된 것부터 지운다
 */
function createRateLimit({perMinuteUser = 240, perMinuteAnon = 60, now = () => Date.now()} = {}) {
  const hits = new Map();
  function allow(key, signedIn) {
    const t = now();
    const limit = signedIn ? perMinuteUser : perMinuteAnon;
    let entry = hits.get(key);
    if (!entry || t - entry.start >= 60 * 1000) {
      hits.delete(key);
      entry = {start: t, count: 0};
      hits.set(key, entry);
      if (hits.size > 5000) hits.delete(hits.keys().next().value);
    }
    entry.count += 1;
    return entry.count <= limit;
  }
  return {allow};
}

module.exports = {createKakaoHours, createRateLimit, periodsOf, photoOf, placeOf};
