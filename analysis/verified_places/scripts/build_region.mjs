// 서울 밖 맛집차트(collect_chart.mjs 결과) → 카카오 위치·업종·시군구 확인 → 시도별 앱 자산
// 사용: node build_region.mjs <dart_defines.json> <chart 폴더(시도 키 폴더들이 든 곳)> <assets/data 폴더> <YYYY-MM> <brand_store_counts.json> [시도 키 …]
// 결과: <assets/data>/verified_places_<시도 키>.json (서울 자산과 같은 모양)
//   - g: 가게의 시군구 = 카카오 주소의 region_2depth_name ('부산진구', '수원시 팔달구'). 앱이 기준 위치를 같은 방법으로 읽는다.
//   - r[0]: 순위가 나온 목록의 시군구. 목록 가게들의 g 중 가장 많은 것 (카카오가 쓰는 새 이름과 맞춘다. 예: 인천 중구 → 제물포구)
import fs from 'node:fs';
import path from 'node:path';
import { classifyChains, loadCounts } from './chain_rules.mjs';

const [, , definesPath, chartDir, assetDir, month, countsPath, ...only] = process.argv;
const key = JSON.parse(fs.readFileSync(definesPath, 'utf8')).KAKAO_REST_API_KEY;
const headers = { Authorization: `KakaoAK ${key}` };
const KINDS = ['전체', '한식', '외국식', '카페&베이커리', '기타'];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const norm = (s) => (s || '').replace(/\s/g, '');

async function call(p, params) {
  const url = new URL(`https://dapi.kakao.com${p}`);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, String(v));
  for (let attempt = 0; attempt < 5; attempt++) {
    const res = await fetch(url, { headers });
    if (res.ok) return res.json();
    if (res.status === 400) return { documents: [] };
    await sleep(500 * (attempt + 1));
  }
  throw new Error('카카오 재시도 초과');
}

const cachePath = path.join(path.dirname(process.argv[1]), 'kakao_cache_kr.json');
const cache = fs.existsSync(cachePath) ? JSON.parse(fs.readFileSync(cachePath, 'utf8')) : {};
const counts = loadCounts(countsPath);

// 주소에서 시군구 뒤 도로명 부분 ('부산 부산진구 거제대로 70' → '거제대로70'). 시군구까지만 있으면 ''.
function roadTail(addr) {
  const t = addr.trim().split(/\s+/);
  let i = 1;
  while (i < t.length && /[시군구]$/.test(t[i])) i++;
  return norm(t.slice(i).join(' '));
}

/** 카카오 분류가 음식점·카페(또는 먹거리 판매)인지 */
function isFoodCat(cat) {
  return /^(음식점|카페)/.test(cat) || /식품|제과|떡|정육|수산|반찬/.test(cat);
}

async function enrich(p) {
  const cached = cache[`${p.name}|${p.addr}`];
  // 예전에 음식점이 아닌 곳(같은 건물 주차장 등)으로 맞춘 기록은 다시 찾는다 (2026-12-09)
  if (cached && (!cached.kakaoCat || !/^교통,수송/.test(cached.kakaoCat)) && (!cached.kakaoCat || isFoodCat(cached.kakaoCat) || cached.rechecked)) return Object.assign(p, cached);
  const tail = roadTail(p.addr);
  const a = tail ? (await call('/v2/local/search/address.json', { query: p.addr })).documents?.[0] : null;
  if (a) {
    p.x = Number(a.x);
    p.y = Number(a.y);
    p.region2 = a.address?.region_2depth_name || a.road_address?.region_2depth_name || '';
  }
  const area = p.addr.split(/\s+/).slice(0, 3).join(' ');
  const params = a
    ? { query: p.name, x: a.x, y: a.y, radius: 300, sort: 'accuracy', size: 5 }
    : { query: `${area} ${p.name}`, size: 5 };
  const food = (d) => (d.category_group_code === 'FD6' || d.category_group_code === 'CE7' ? 0 : 1);
  const found = ((await call('/v2/local/search/keyword.json', params)).documents ?? [])
    .map((d, i) => ({ d, i }))
    .sort((x, y) => food(x.d) - food(y.d) || x.i - y.i)
    .map(({ d }) => d);
  const short = norm(p.name.replace(/\s+\S*(점|본관)$/, '')).slice(0, 4);
  const similar = (d) => short.length >= 2 && (norm(d.place_name).includes(short) || norm(p.name).includes(norm(d.place_name).slice(0, 4)));
  // 같은 주소라도 음식점·카페를 먼저 (외식일번가 부산본점이 같은 주소 주차장으로 잡히던 것). 음식점이 아니면 이름이 비슷할 때만
  const sameAddr = (d) => tail && norm(d.road_address_name).endsWith(tail);
  const isFood = (d) => food(d) === 0;
  const m = found.find((d) => isFood(d) && sameAddr(d)) ?? found.find((d) => isFood(d) && similar(d)) ?? found.find((d) => sameAddr(d) && similar(d) && !/^교통,수송/.test(d.category_name)) ?? null;
  if (m) {
    p.kakaoId = m.id;
    p.kakaoName = m.place_name;
    p.kakaoCat = m.category_name;
    if (p.x == null) {
      p.x = Number(m.x);
      p.y = Number(m.y);
    }
  }
  if (p.x != null && !p.region2) {
    const r = (await call('/v2/local/geo/coord2address.json', { x: p.x, y: p.y })).documents?.[0];
    p.region2 = r?.address?.region_2depth_name || r?.road_address?.region_2depth_name || '';
  }
  cache[`${p.name}|${p.addr}`] = { x: p.x ?? null, y: p.y ?? null, region2: p.region2 ?? '', kakaoId: p.kakaoId ?? null, kakaoName: p.kakaoName ?? null, kakaoCat: p.kakaoCat ?? null, rechecked: true };
  return p;
}

const sidos = fs.readdirSync(chartDir).filter((d) => fs.statSync(path.join(chartDir, d)).isDirectory() && (!only.length || only.includes(d)));
for (const sido of sidos) {
  // 1. 순위 읽기 (목록 = 시군구 코드)
  const lists = {};
  const places = new Map();
  for (const f of fs.readdirSync(path.join(chartDir, sido)).filter((f) => f.endsWith('.json'))) {
    const data = JSON.parse(fs.readFileSync(path.join(chartDir, sido, f), 'utf8'));
    lists[data.code] = { chartGu: data.gu, members: [] };
    for (const kind of KINDS) {
      for (const who of ['L', 'V']) {
        for (const line of data.views?.[kind]?.[who] ?? []) {
          const [rank, cat, rawName, addr] = line.split('|');
          const name = rawName.replace(/\s*\[[^\]]*\]\s*$/, '').trim();
          if (!name) continue;
          const id = `${name}|${addr}`;
          if (!places.has(id)) places.set(id, { name, addr, chartCat: cat, ranks: [] });
          const p = places.get(id);
          p.ranks.push({ list: data.code, kind, who, rank: Number(rank) });
          if (kind === '전체') lists[data.code].members.push(p);
        }
      }
    }
  }
  const list = [...places.values()];
  console.log(`${sido}: 시군구 ${Object.keys(lists).length}곳, 가게 ${list.length}곳`);

  // 2. 카카오 확인 (동시에 5개씩)
  let next = 0;
  await Promise.all(
    Array.from({ length: 5 }, async () => {
      while (next < list.length) {
        const p = list[next++];
        try {
          await enrich(p);
        } catch (e) {
          p.error = e.message;
        }
      }
    }),
  );
  fs.writeFileSync(cachePath, JSON.stringify(cache));

  // 3. 목록 시군구 이름: 그 목록 '전체' 가게들의 시군구 중 가장 많은 것 (세종은 시군구가 없어 '')
  for (const l of Object.values(lists)) {
    const tally = {};
    for (const p of l.members) if (p.region2) tally[p.region2] = (tally[p.region2] || 0) + 1;
    l.gu = sido === 'sejong' ? '' : Object.entries(tally).sort((a, b) => b[1] - a[1])[0]?.[0] ?? l.chartGu;
  }

  // 4. 체인
  for (const p of list) p.chain = null;
  classifyChains(list, counts);

  // 5. 앱 자산
  const out = list
    .filter((p) => p.x != null && p.y != null)
    .map((p) => ({
      n: p.name,
      g: sido === 'sejong' ? '' : p.region2 || '',
      a: p.addr,
      lat: Number(p.y.toFixed(6)),
      lng: Number(p.x.toFixed(6)),
      c: p.kakaoCat ?? '',
      cc: p.chartCat ?? '',
      k: p.kakaoId ?? '',
      r: p.ranks.map((r) => [lists[r.list].gu, r.kind, r.who, r.rank]),
      ...(p.chain ? { ch: 1 } : {}),
    }));
  const outPath = path.join(assetDir, `verified_places_${sido}.json`);
  fs.writeFileSync(outPath, JSON.stringify({ month, source: '한국관광공사 맛집차트(T맵 목적지 검색)', walkLimitMin: 20, places: out }));
  const missing = list.filter((p) => p.x == null).length;
  console.log(`  → ${out.length}곳 (체인 ${out.filter((p) => p.ch).length}, 위치 못 찾음 ${missing}, 오류 ${list.filter((p) => p.error).length}), ${(fs.statSync(outPath).size / 1024).toFixed(0)}KB`);
  // 빈 목록(예: 화성시 41590은 2026년 구 넷으로 나뉘어 옛 코드에는 순위가 없다)은 빼고 적는다
  console.log(`  목록: ${Object.values(lists).filter((l) => l.members.length > 0).map((l) => l.gu || '(시군구 없음)').join(', ')}`);
}
