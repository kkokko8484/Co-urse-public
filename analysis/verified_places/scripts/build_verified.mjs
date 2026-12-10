// 서울 맛집차트(구별 전체+종류별, 현지인·외지인) → 가게 위치·업종·체인 확인 → 법정동마다 걸어서 20분 안 목록
// 사용:
//   새 달 순위:   node build_verified.mjs <dart_defines.json> <구별 순위 폴더> <seoul_dong_points.json> <out dir> <YYYY-MM> [brand_store_counts.json]
//   다시 계산만:  node build_verified.mjs <dart_defines.json> <seoul_places_YYYY-MM.json> <seoul_dong_points.json> <out dir> <YYYY-MM> [brand_store_counts.json]
//   (두 번째 인자가 .json이면 이미 카카오로 확인한 가게 파일을 그대로 쓰고, 체인·동별 목록만 다시 계산한다)
// 체인 기준은 앱 lib/services/chain_store.dart와 같다 (2026-12-02):
//   1. 잘 알려진 큰 프랜차이즈 이름으로 시작하면 체인
//   2. 카카오 업종 끝이 브랜드이고 이름에 그 브랜드가 있거나, 이름에 '직영점'이 있으면 그 브랜드의 전국 매장 수를 보고
//      30곳 이상일 때만 체인 (매장 수는 brand_store_counts.json, 모르면 체인)
//   3. 드라이브스루는 언제나 뺀다
import fs from 'node:fs';
import path from 'node:path';
import { MIN_CHAIN_STORES, classifyChains, loadCounts } from './chain_rules.mjs';

const [, , definesPath, source, dongsPath, outDir, month, countsPath] = process.argv;
fs.mkdirSync(outDir, { recursive: true });

const KINDS = ['전체', '한식', '외국식', '카페&베이커리', '기타'];
const KIND_LABEL = { 한식: '한식', 외국식: '외국식', '카페&베이커리': '카페·빵', 기타: '분식·간식' };
const WALK_LIMIT_MIN = 20;
const walkMin = (m) => Math.max(1, Math.ceil((m * 1.3) / (4000 / 60)));

// 태그에는 그 가게의 차트 업종을 쓴다 (종류 목록 안 순위라 실제 그 업종 안 순위와 같거나 더 높다)
const CAT_LABEL = { 제과점: '빵집', 카페기타: '카페', 커피전문점: '카페', 이색카페: '카페', 테마카페: '카페', 전통찻집: '찻집', 분식: '분식', 샤브샤브: '샤브샤브', 패스트푸드: '패스트푸드', '떡/한과': '떡집', 치킨: '치킨', 죽: '죽', '다이어트/샐러드': '샐러드', 중식: '중식', 일식: '일식', 세계요리: '세계음식', 패밀리레스토랑: '레스토랑', 부페: '뷔페', 전문음식점: '외국식', 음식점기타: '음식점', 한식: '한식' };

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function meters(a, b) {
  const R = 6371000;
  const rad = Math.PI / 180;
  const dLat = (b.y - a.y) * rad;
  const dLng = (b.x - a.x) * rad;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.y * rad) * Math.cos(b.y * rad) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}
const norm = (s) => (s || '').replace(/\s/g, '');
const squash = (s) => norm(s).toLowerCase();

let list;
if (source.endsWith('.json')) {
  // 다시 계산만: 카카오로 확인해 둔 가게를 그대로 쓴다
  list = JSON.parse(fs.readFileSync(source, 'utf8')).places.map((p) => ({ ...p, chain: null }));
  console.log(`가게 파일 다시 씀: ${list.length}곳`);
} else {
  const key = JSON.parse(fs.readFileSync(definesPath, 'utf8')).KAKAO_REST_API_KEY;
  const headers = { Authorization: `KakaoAK ${key}` };
  async function call(p, params) {
    const url = new URL(`https://dapi.kakao.com${p}`);
    for (const [k, v] of Object.entries(params)) url.searchParams.set(k, String(v));
    for (let attempt = 0; attempt < 4; attempt++) {
      const res = await fetch(url, { headers });
      if (res.ok) return res.json();
      if (res.status === 400) return { documents: [] };
      await sleep(400 * (attempt + 1));
    }
    throw new Error('카카오 재시도 초과');
  }

  // 1. 차트 읽기
  const chart = {};
  const places = new Map();
  for (const f of fs.readdirSync(source).filter((f) => f.endsWith('.json'))) {
    const data = JSON.parse(fs.readFileSync(path.join(source, f), 'utf8'));
    chart[data.gu] = data.views;
    for (const kind of KINDS) {
      for (const who of ['L', 'V']) {
        for (const line of data.views?.[kind]?.[who] ?? []) {
          const [rank, cat, rawName, addr] = line.split('|');
          const name = rawName.replace(/\s*\[[^\]]*\]\s*$/, '').trim();
          const id = `${name}|${addr}`;
          // 가게가 실제로 있는 구는 주소에서 (다른 구 목록에 올라온 가게도 있음), 순위에는 그 목록의 구를 남긴다
          const addrGu = (addr.split(' ')[1] || '').endsWith('구') ? addr.split(' ')[1] : data.gu;
          if (!places.has(id)) places.set(id, { name, addr, gu: addrGu, chartCat: cat, ranks: [] });
          places.get(id).ranks.push({ gu: data.gu, kind, who: who === 'L' ? 'local' : 'visitor', rank: Number(rank) });
        }
      }
    }
  }
  console.log(`구 ${Object.keys(chart).length}곳, 고유 가게 ${places.size}곳`);
  fs.writeFileSync(path.join(outDir, `seoul_chart_${month}.json`), JSON.stringify({ source: '한국관광공사 대한민국 구석구석 · 운전자 음식점 검색 순위(T맵)', month, gu: chart }, null, 1));

  // 2. 카카오로 위치·업종 확인 (동시에 5개씩). 결과는 스크립트 옆에 저장해 두고 다음 달에 같은 가게면 다시 묻지 않는다.
  list = [...places.values()];
  const cachePath = path.join(path.dirname(process.argv[1]), 'kakao_cache.json');
  const cache = fs.existsSync(cachePath) ? JSON.parse(fs.readFileSync(cachePath, 'utf8')) : {};
  let next = 0;
  async function enrich() {
    while (next < list.length) {
      const p = list[next++];
      const cached = cache[`${p.name}|${p.addr}`];
      if (cached) { Object.assign(p, cached); continue; }
      try {
        // 주소가 '서울 노원구'처럼 구까지만 있으면 주소로 위치를 잡지 않는다 (구 한가운데가 잡힘)
        const tail = norm(p.addr).split(p.gu)[1] || '';
        const a = tail
          ? (await call('/v2/local/search/address.json', { query: p.addr })).documents?.[0]
          : null;
        if (a) { p.x = Number(a.x); p.y = Number(a.y); }
        const params = a
          ? { query: p.name, x: a.x, y: a.y, radius: 300, sort: 'accuracy', size: 5 }
          : { query: `${p.gu} ${p.name}`, size: 5 };
        // 음식점·카페 항목을 앞으로 (같은 주소의 주차장 같은 항목을 잡지 않게)
        const food = (d) => (d.category_group_code === 'FD6' || d.category_group_code === 'CE7' ? 0 : 1);
        const found = ((await call('/v2/local/search/keyword.json', params)).documents ?? [])
          .map((d, i) => ({ d, i }))
          .sort((x, y) => food(x.d) - food(y.d) || x.i - y.i)
          .map(({ d }) => d);
        // 도로명이 같거나, 이름이 비슷한 곳만 같은 가게로 본다 (옆 가게를 잘못 잡지 않게)
        const short = norm(p.name.replace(/\s+\S*(점|본관)$/, '')).slice(0, 4);
        const similar = (d) => short.length >= 2 && (norm(d.place_name).includes(short) || norm(p.name).includes(norm(d.place_name).slice(0, 4)));
        const m = found.find((d) => tail && norm(d.road_address_name).endsWith(tail))
          ?? found.find((d) => similar(d) && (d.address_name || '').includes(p.gu))
          ?? null;
        if (m) {
          p.kakaoId = m.id;
          p.kakaoName = m.place_name;
          p.kakaoCat = m.category_name;
          if (p.x == null) { p.x = Number(m.x); p.y = Number(m.y); }
        }
      } catch (e) {
        p.error = e.message;
      }
    }
  }
  await Promise.all(Array.from({ length: 5 }, enrich));
  for (const p of list) {
    if (p.error) continue;
    cache[`${p.name}|${p.addr}`] = { x: p.x ?? null, y: p.y ?? null, kakaoId: p.kakaoId ?? null, kakaoName: p.kakaoName ?? null, kakaoCat: p.kakaoCat ?? null };
  }
  fs.writeFileSync(cachePath, JSON.stringify(cache));
}

// 3. 체인·드라이브스루 가늠 (앱 ChainStore와 같은 순서, chain_rules.mjs)
const counts = loadCounts(countsPath);
const smallBrands = classifyChains(list, counts);

// 4. 법정동마다 걸어서 20분 안
const dongs = JSON.parse(fs.readFileSync(dongsPath, 'utf8')).dongs;
const kept = list.filter((p) => p.x != null && !p.chain);
function sortKey(p) {
  const all = p.ranks.filter((r) => r.kind === '전체');
  const tier = all.length ? 0 : 1;
  const pool = tier === 0 ? all : p.ranks;
  const local = pool.filter((r) => r.who === 'local');
  const best = (local.length ? local : pool).reduce((a, b) => (b.rank < a.rank ? b : a));
  return { tier, local: local.length ? 0 : 1, rank: best.rank, best };
}
function tagOf(p) {
  const { tier, best } = sortKey(p);
  if (tier === 0) return `${best.who === 'local' ? '현지인' : '방문객'} ${best.rank}위`;
  const label = best.kind === '한식' ? '한식' : (CAT_LABEL[p.chartCat] || KIND_LABEL[best.kind]);
  return `${label} ${best.rank}위`;
}
const placeIds = new Map(list.map((p, i) => [p, i]));
const dongOut = [];
for (const d of dongs) {
  const here = { x: d.kx, y: d.ky };
  const near = [];
  const nearAllOnly = [];
  for (const p of kept) {
    const w = walkMin(meters(here, p));
    if (w > WALK_LIMIT_MIN) continue;
    near.push({ p, w });
    if (p.ranks.some((r) => r.kind === '전체')) nearAllOnly.push(p);
  }
  near.sort((a, b) => {
    const ka = sortKey(a.p);
    const kb = sortKey(b.p);
    return ka.tier - kb.tier || ka.local - kb.local || ka.rank - kb.rank || a.w - b.w;
  });
  dongOut.push({
    gu: d.gu,
    dong: d.dong,
    x: d.kx,
    y: d.ky,
    count: near.length,
    countAllOnly: nearAllOnly.length,
    places: near.map(({ p, w }) => ({ i: placeIds.get(p), walk: w, tag: tagOf(p) })),
  });
}

// 5. 저장
const placesOut = list.map((p) => ({
  name: p.name,
  gu: p.gu,
  addr: p.addr,
  x: p.x ?? null,
  y: p.y ?? null,
  chartCat: p.chartCat,
  kakaoId: p.kakaoId ?? null,
  kakaoName: p.kakaoName ?? null,
  kakaoCat: p.kakaoCat ?? null,
  chain: p.chain,
  ranks: p.ranks,
}));
fs.writeFileSync(path.join(outDir, `seoul_places_${month}.json`), JSON.stringify({ month, walkLimitMin: WALK_LIMIT_MIN, minChainStores: MIN_CHAIN_STORES, places: placesOut }, null, 1));
fs.writeFileSync(path.join(outDir, `seoul_dongs_${month}.json`), JSON.stringify({ month, walkLimitMin: WALK_LIMIT_MIN, dongs: dongOut }));

// 6. 요약
const bucket = (n) => (n === 0 ? '0곳' : n < 3 ? '1~2곳' : n < 5 ? '3~4곳' : n < 10 ? '5~9곳' : '10곳+');
const dist = {};
const distAll = {};
for (const d of dongOut) {
  dist[bucket(d.count)] = (dist[bucket(d.count)] || 0) + 1;
  distAll[bucket(d.countAllOnly)] = (distAll[bucket(d.countAllOnly)] || 0) + 1;
}
const order = ['0곳', '1~2곳', '3~4곳', '5~9곳', '10곳+'];
console.log(`위치 못 찾음 ${list.filter((p) => p.x == null).length}곳, 카카오 이름 못 맞춤 ${list.filter((p) => !p.kakaoId).length}곳`);
console.log(`체인으로 뺀 곳 ${list.filter((p) => p.chain).length}곳 (매장 ${MIN_CHAIN_STORES}곳 미만이라 남긴 브랜드 가게 ${Object.values(smallBrands).reduce((n, b) => n + b.places.length, 0)}곳)`);
console.log(`동 ${dongOut.length}곳 · 종류별 포함: ${order.map((k) => `${k} ${dist[k] || 0}`).join(', ')}`);
console.log(`동 ${dongOut.length}곳 · 전체 순위만: ${order.map((k) => `${k} ${distAll[k] || 0}`).join(', ')}`);
console.log('남긴 작은 브랜드: ' + Object.entries(smallBrands).sort((a, b) => b[1].places.length - a[1].places.length).map(([b, v]) => `${b}(${v.stores}곳: ${v.places.join('/')})`).join(', '));
