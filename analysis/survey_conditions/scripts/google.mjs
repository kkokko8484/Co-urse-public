// Google 장소 정보에 Atmosphere 항목(단체·주차·화장실 등)이 채워져 있나 (2026-12-03)
// 앱의 PlaceInfoService.lookupAt 과 같은 순서: 이름으로 id만 검색(무료, 700m 네모 안, 2개) → 상세 조회로 같은 곳인지 확인
// → 못 찾으면 근처 우선(300m) 검색 1개 더. 상세 조회에 Atmosphere 항목을 넣어서 1,000번에 $25 등급으로 청구된다.
// 사용: node google.mjs <dart_defines.json> <sample.json> <out google.json> [처음 몇 곳만]
import fs from 'node:fs';
import { loadKeys, sleep, normalizeName, coreName } from './common.mjs';

const [, , definesPath, samplePath, outPath, limitArg] = process.argv;
const { google } = loadKeys(definesPath);
const sample = JSON.parse(fs.readFileSync(samplePath, 'utf8'));
const places = limitArg ? sample.places.slice(0, Number(limitArg)) : sample.places;
const base = 'https://places.googleapis.com/v1';

const atmosphere = [
  'goodForGroups', 'parkingOptions', 'restroom', 'reservable', 'outdoorSeating', 'goodForChildren',
  'allowsDogs', 'servesDessert', 'servesCoffee', 'paymentOptions', 'accessibilityOptions',
];
const detailMask = ['id', 'displayName', 'formattedAddress', 'location', 'primaryType', 'nationalPhoneNumber', 'userRatingCount', ...atmosphere].join(',');

function rectangleAround(lat, lng, meters) {
  const dLat = meters / 111320;
  const dLng = meters / (111320 * Math.cos((lat * Math.PI) / 180));
  return { low: { latitude: lat - dLat, longitude: lng - dLng }, high: { latitude: lat + dLat, longitude: lng + dLng } };
}

async function searchIds(query, lat, lng, { maxResults = 2, radius = 700, bias = false } = {}) {
  const body = { textQuery: query, languageCode: 'ko', regionCode: 'KR', pageSize: maxResults };
  if (bias) body.locationBias = { circle: { center: { latitude: lat, longitude: lng }, radius } };
  else body.locationRestriction = { rectangle: rectangleAround(lat, lng, radius) };
  const res = await fetch(`${base}/places:searchText`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Goog-Api-Key': google, Referer: 'https://course-80961.web.app/', 'X-Goog-FieldMask': 'places.id' },
    body: JSON.stringify(body),
  });
  if (!res.ok) throw new Error(`검색 ${res.status} ${(await res.text()).slice(0, 200)}`);
  return ((await res.json()).places ?? []).map((p) => p.id).filter(Boolean);
}

let detailCalls = 0;
async function details(id) {
  detailCalls++;
  const res = await fetch(`${base}/places/${id}?languageCode=ko&regionCode=KR`, {
    headers: { 'X-Goog-Api-Key': google, Referer: 'https://course-80961.web.app/', 'X-Goog-FieldMask': detailMask },
  });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error(`상세 ${res.status} ${(await res.text()).slice(0, 200)}`);
  return res.json();
}

// PlaceInfoService.isSamePlace 를 옮긴 것
const wideTypes = new Set(['park', 'city_park', 'national_park', 'state_park', 'garden', 'botanical_garden', 'hiking_area', 'lake', 'beach', 'plaza', 'cultural_landmark', 'historical_landmark', 'historical_place', 'monument', 'tourist_attraction', 'museum', 'art_museum', 'history_museum', 'cultural_center', 'amusement_park', 'amusement_center', 'theme_park', 'water_park', 'zoo', 'aquarium', 'convention_center', 'stadium', 'university', 'shopping_mall', 'market']);
const bigrams = (s) => new Set([...Array(Math.max(0, s.length - 1)).keys()].map((i) => s.slice(i, i + 2)));
function isSameName(kakaoName, googleName) {
  const core = coreName(kakaoName);
  const target = normalizeName(googleName);
  if (!core || !target) return false;
  if (target.includes(core)) return true;
  const pairs = bigrams(core);
  const targetPairs = bigrams(target);
  if (!pairs.size || !targetPairs.size) return false;
  const shared = [...pairs].filter((p) => targetPairs.has(p)).length;
  return shared / pairs.size >= 0.6 || (target.length >= 3 && shared / targetPairs.size >= 0.6);
}
const phoneKey = (p) => {
  const d = (p || '').replace(/\D/g, '').replace(/^82/, '0');
  return /^(15|16|18|050)/.test(d) ? '' : d;
};
const roadKey = (a) => {
  const m = (a || '').match(/([가-힣A-Za-z0-9]+(?:로|길))\s*(\d+(?:-\d+)?)/);
  return m ? `${m[1]}${m[2]}` : '';
};
function meters(lat1, lng1, lat2, lng2) {
  const r = 6371000;
  const rad = (d) => (d * Math.PI) / 180;
  const h = Math.sin(rad(lat2 - lat1) / 2) ** 2 + Math.cos(rad(lat1)) * Math.cos(rad(lat2)) * Math.sin(rad(lng2 - lng1) / 2) ** 2;
  return 2 * r * Math.asin(Math.sqrt(h));
}
function isSamePlace(place, g) {
  const m = meters(Number(place.y), Number(place.x), g.location.latitude, g.location.longitude);
  if (m > 1000) return false;
  const phone = phoneKey(place.phone);
  if (phone && phone === phoneKey(g.nationalPhoneNumber)) return true;
  const road = roadKey(place.road);
  const sameName = isSameName(place.name, g.displayName?.text ?? '');
  const sameRoad = !!road && road === roadKey(g.formattedAddress);
  if (sameRoad && sameName) return true;
  const kc = coreName(place.name);
  const gc = normalizeName(g.displayName?.text ?? '');
  if ((sameRoad || m <= 30) && kc.length >= 2 && gc.length >= 2 && (kc.includes(gc) || gc.includes(kc))) return true;
  if (m <= 300 && normalizeName(place.name) === gc) return true;
  return m <= (wideTypes.has(g.primaryType) ? 700 : 100) && sameName;
}

const results = [];
for (const place of places) {
  const lat = Number(place.y);
  const lng = Number(place.x);
  let found = null;
  const checked = new Set();
  for (const id of await searchIds(place.name, lat, lng)) {
    checked.add(id);
    const g = await details(id);
    if (g && isSamePlace(place, g)) {
      found = g;
      break;
    }
  }
  if (!found) {
    for (const id of (await searchIds(place.name, lat, lng, { maxResults: 1, radius: 300, bias: true })).filter((i) => !checked.has(i))) {
      const g = await details(id);
      if (g && isSamePlace(place, g)) found = g;
    }
  }
  const row = { id: place.id, kind: place.kind, name: place.name, station: place.station, found: !!found };
  if (found) {
    row.googleName = found.displayName?.text;
    row.reviews = found.userRatingCount ?? 0;
    for (const f of atmosphere) row[f] = found[f] ?? null;
  }
  results.push(row);
  console.log(`${place.kind} ${place.name}: ${found ? `${row.googleName} (리뷰 ${row.reviews}) ` + atmosphere.filter((f) => row[f] != null).join(',') : 'Google에 없음'}`);
  await sleep(150);
}
fs.writeFileSync(outPath, JSON.stringify({ measuredAt: new Date().toISOString(), detailCalls, results }, null, 1));
console.log(`상세 조회 ${detailCalls}번 (Enterprise + Atmosphere, 1,000번에 $25 → 약 $${((detailCalls * 25) / 1000).toFixed(2)}) → ${outPath}`);
