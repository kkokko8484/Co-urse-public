// 도보 시간 정확도 확인용: 카카오 좌표 / TMAP 입구 좌표 / 옵션별로 TMAP 보행자 경로를 비교한다.
// 사용: node walk_probe.mjs <dart_defines.json 경로>
import fs from 'node:fs';

const keys = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const TMAP = keys.TMAP_APP_KEY;
const KAKAO = keys.KAKAO_REST_API_KEY;

async function kakao(query) {
  const r = await fetch('https://dapi.kakao.com/v2/local/search/keyword.json?size=1&query=' + encodeURIComponent(query), {
    headers: { Authorization: 'KakaoAK ' + KAKAO },
  });
  const j = await r.json();
  const d = j.documents?.[0];
  return d ? { name: d.place_name, x: +d.x, y: +d.y, cat: d.category_name } : null;
}

async function tmapPoi(query, near) {
  const params = {
    version: '1', searchKeyword: query, resCoordType: 'WGS84GEO', reqCoordType: 'WGS84GEO', count: '3',
  };
  if (near) Object.assign(params, { centerLon: String(near.x), centerLat: String(near.y), radius: '1', searchtypCd: 'R' });
  const r = await fetch('https://apis.openapi.sk.com/tmap/pois?' + new URLSearchParams(params), {
    headers: { appKey: TMAP, Accept: 'application/json' },
  });
  if (r.status !== 200) return { status: r.status, text: (await r.text()).slice(0, 160) };
  const j = await r.json();
  const p = j.searchPoiInfo?.pois?.poi?.[0];
  if (!p) return null;
  return {
    id: p.id, name: p.name,
    front: [+p.frontLon, +p.frontLat], noor: [+p.noorLon, +p.noorLat], pns: [+p.pnsLon, +p.pnsLat],
    fields: Object.keys(p).filter((k) => /lat|lon|id/i.test(k)).join(','),
  };
}

async function route(a, b, extra = {}) {
  const body = {
    startX: String(a[0]), startY: String(a[1]), endX: String(b[0]), endY: String(b[1]),
    startName: encodeURIComponent('출발'), endName: encodeURIComponent('도착'),
    reqCoordType: 'WGS84GEO', resCoordType: 'WGS84GEO', searchOption: '0', ...extra,
  };
  const r = await fetch('https://apis.openapi.sk.com/tmap/routes/pedestrian?version=1', {
    method: 'POST',
    headers: { appKey: TMAP, 'Content-Type': 'application/json', Accept: 'application/json' },
    body: JSON.stringify(body),
  });
  if (r.status !== 200) return { status: r.status, text: (await r.text()).slice(0, 160) };
  const j = await r.json();
  const f = j.features || [];
  const p0 = f[0]?.properties || {};
  const turn = {};
  const fac = {};
  for (const x of f) {
    const pr = x.properties || {};
    if (x.geometry?.type === 'Point' && pr.turnType != null) turn[pr.turnType] = (turn[pr.turnType] || 0) + 1;
    if (x.geometry?.type === 'LineString' && pr.facilityType != null) fac[pr.facilityType] = (fac[pr.facilityType] || 0) + 1;
  }
  const crosswalks = Object.entries(turn).filter(([t]) => +t >= 211 && +t <= 217).reduce((s, [, n]) => s + n, 0);
  return {
    dist: p0.totalDistance, sec: p0.totalTime,
    min: p0.totalTime ? Math.round(p0.totalTime / 60) : null,
    mPerMin: p0.totalDistance && p0.totalTime ? +(p0.totalDistance / (p0.totalTime / 60)).toFixed(1) : null,
    crosswalks, turn, fac,
  };
}

function meters(a, b) {
  const R = 6371000, rad = (d) => (d * Math.PI) / 180;
  const dLat = rad(b[1] - a[1]), dLng = rad(b[0] - a[0]);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a[1])) * Math.cos(rad(b[1])) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}

const pairs = [
  ['통인스윗', '사직근린공원'],
  ['어퍼스트로피 종로', '무무대전망대'],
  ['배화여자대학교', '통인스윗'],
  ['경복궁역 3호선', '무무대전망대'],
];

for (const [fromQ, toQ] of pairs) {
  const ka = await kakao(fromQ);
  const kb = await kakao(toQ);
  if (!ka || !kb) { console.log('카카오 검색 실패', fromQ, toQ); continue; }
  const A = [ka.x, ka.y], B = [kb.x, kb.y];
  const straight = meters(A, B);
  const est = { m: Math.round(straight * 1.3), min: Math.max(1, Math.ceil((straight * 1.3) / (4000 / 60))) };
  console.log(`\n=== ${ka.name} → ${kb.name}  (${kb.cat})`);
  console.log(`직선 ${Math.round(straight)}m | 앱 어림값(×1.3, 시속4km) ${est.m}m ${est.min}분`);

  const now = await route(A, B);
  console.log('지금 앱(카카오 좌표, 추천):', JSON.stringify(now));
  console.log('  speed=4 :', JSON.stringify(await route(A, B, { speed: '4' })));
  console.log('  speed=5 :', JSON.stringify(await route(A, B, { speed: '5' })));
  console.log('  최단(10):', JSON.stringify(await route(A, B, { searchOption: '10' })));
  console.log('  계단제외(30):', JSON.stringify(await route(A, B, { searchOption: '30' })));

  const pa = await tmapPoi(ka.name, ka);
  const pb = await tmapPoi(kb.name, kb);
  console.log('TMAP POI 출발:', JSON.stringify(pa));
  console.log('TMAP POI 도착:', JSON.stringify(pb));
  if (pa?.front && pb?.front && pa.front[0] && pb.front[0]) {
    console.log(`  카카오↔TMAP입구 거리: 출발 ${Math.round(meters(A, pa.front))}m, 도착 ${Math.round(meters(B, pb.front))}m`);
    console.log('  입구 좌표 경로:', JSON.stringify(await route(pa.front, pb.front)));
  }
  if (pb?.id) console.log('  endPoiId 경로:', JSON.stringify(await route(A, B, { endPoiId: String(pb.id) })));
}
