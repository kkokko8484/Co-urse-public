// 체인으로 잡힌 브랜드마다 전국 매장 수를 카카오로 센다 (매장이 몇 개뿐인 브랜드는 체인으로 보지 않으려고, 2026-12-02)
// 브랜드 이름으로 음식점(FD6)·카페(CE7)를 찾아, 가게 이름이 브랜드로 시작하는 곳만 센다 (카카오는 한 검색에 최대 45곳).
// 사용: node brand_counts.mjs <dart_defines.json> <seoul_places_YYYY-MM.json> <lib/services/chain_store.dart> <out.json>
import fs from 'node:fs';

const [, , definesPath, placesPath, chainStorePath, outPath] = process.argv;
const key = JSON.parse(fs.readFileSync(definesPath, 'utf8')).KAKAO_REST_API_KEY;
const headers = { Authorization: `KakaoAK ${key}` };
const squash = (s) => (s || '').replace(/\s+/g, '').toLowerCase();

// 1. 브랜드 모으기: 데이터에서 체인으로 잡힌 브랜드 + 앱의 잘 알려진 프랜차이즈 목록 + 직영점 이름 앞부분
const places = JSON.parse(fs.readFileSync(placesPath, 'utf8')).places;
const brands = new Set();
for (const p of places) {
  if (!p.chain) continue;
  if (p.chain.startsWith('brand:')) brands.add(p.chain.slice(6));
  else if (p.chain.startsWith('name:')) brands.add(p.chain.slice(5));
  else if (p.chain === 'direct-store') brands.add(p.name.replace(/\s*\S*직영점$/, '').trim());
}
const dart = fs.readFileSync(chainStorePath, 'utf8');
const knownBlock = dart.slice(dart.indexOf('_known = <String>['), dart.indexOf('];', dart.indexOf('_known = <String>[')));
for (const m of knownBlock.matchAll(/'([^']+)'/g)) brands.add(m[1]);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function page(query, group, n) {
  const url = new URL('https://dapi.kakao.com/v2/local/search/keyword.json');
  url.searchParams.set('query', query);
  url.searchParams.set('category_group_code', group);
  url.searchParams.set('page', String(n));
  url.searchParams.set('size', '15');
  for (let a = 0; a < 4; a++) {
    const res = await fetch(url, { headers });
    if (res.ok) return res.json();
    if (res.status === 400) return { documents: [], meta: { is_end: true, total_count: 0 } };
    await sleep(400 * (a + 1));
  }
  throw new Error('카카오 재시도 초과');
}

// 2. 브랜드마다: 음식점·카페 각각 최대 3쪽(45곳)에서 이름이 브랜드로 시작하는 곳 수, 많은 쪽을 쓴다
async function count(brand) {
  const b = squash(brand);
  let best = { matched: 0, capped: false, total: 0, group: '' };
  for (const group of ['FD6', 'CE7']) {
    let matched = 0;
    let total = 0;
    let capped = false;
    for (let n = 1; n <= 3; n++) {
      const r = await page(brand, group, n);
      total = r.meta?.total_count ?? total;
      const docs = r.documents ?? [];
      matched += docs.filter((d) => squash(d.place_name).startsWith(b)).length;
      if (r.meta?.is_end || docs.length < 15) break;
      if (n === 3) capped = matched >= 40;
    }
    if (matched > best.matched) best = { matched, capped, total, group };
  }
  return best;
}

const list = [...brands].filter((b) => squash(b).length >= 2);
const out = {};
let next = 0;
async function worker() {
  while (next < list.length) {
    const brand = list[next++];
    try {
      out[brand] = await count(brand);
    } catch (e) {
      out[brand] = { error: e.message };
    }
  }
}
await Promise.all(Array.from({ length: 4 }, worker));
fs.writeFileSync(outPath, JSON.stringify({ measuredAt: new Date().toISOString().slice(0, 10), brands: out }, null, 1));

const rows = Object.entries(out)
  .filter(([, v]) => !v.error)
  .sort((a, b) => a[1].matched - b[1].matched);
console.log(`브랜드 ${rows.length}개 (오류 ${Object.values(out).filter((v) => v.error).length})`);
console.log(rows.map(([k, v]) => `${k} ${v.matched}${v.capped ? '+' : ''}`).join(' | '));
