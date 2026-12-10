// 서울 법정동 목록과 대표 위치: 250m 격자점마다 카카오 좌표→행정구역 조회 (읽기만)
// 사용: node dong_grid.mjs <dart_defines.json> <out.json> [stepMeters]
import fs from 'node:fs';

const [, , definesPath, outPath, stepArg] = process.argv;
const key = JSON.parse(fs.readFileSync(definesPath, 'utf8')).KAKAO_REST_API_KEY;
const headers = { Authorization: `KakaoAK ${key}` };
const step = Number(stepArg || 250);

const box = { s: 37.413, n: 37.716, w: 126.764, e: 127.184 };
const dLat = step / 111320;
const dLng = step / (111320 * Math.cos((37.565 * Math.PI) / 180));
const points = [];
for (let lat = box.s; lat <= box.n; lat += dLat) {
  for (let lng = box.w; lng <= box.e; lng += dLng) points.push([lng, lat]);
}
console.log(`격자점 ${points.length}개 (간격 ${step}m)`);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function region(x, y) {
  const url = `https://dapi.kakao.com/v2/local/geo/coord2regioncode.json?x=${x}&y=${y}`;
  for (let attempt = 0; attempt < 5; attempt++) {
    const res = await fetch(url, { headers });
    if (res.ok) return (await res.json()).documents ?? [];
    if (res.status === 400) return [];
    await sleep(500 * (attempt + 1));
  }
  throw new Error('재시도 초과');
}

const dongs = new Map();
let done = 0;
let failed = 0;
let next = 0;
async function worker() {
  while (next < points.length) {
    const [x, y] = points[next++];
    try {
      const docs = await region(x, y);
      const b = docs.find((d) => d.region_type === 'B');
      const h = docs.find((d) => d.region_type === 'H');
      if (b && b.region_1depth_name === '서울특별시') {
        const k = `${b.region_2depth_name} ${b.region_3depth_name}`;
        let d = dongs.get(k);
        if (!d) {
          d = { gu: b.region_2depth_name, dong: b.region_3depth_name, code: b.code, kx: b.x, ky: b.y, n: 0, sx: 0, sy: 0, h: {} };
          dongs.set(k, d);
        }
        d.n += 1;
        d.sx += x;
        d.sy += y;
        if (h) d.h[h.region_3depth_name] = (d.h[h.region_3depth_name] || 0) + 1;
      }
    } catch (e) {
      failed += 1;
    }
    done += 1;
    if (done % 2000 === 0) console.log(`${done}/${points.length} 동 ${dongs.size} 실패 ${failed}`);
  }
}
await Promise.all(Array.from({ length: 6 }, worker));

const list = [...dongs.values()]
  .map((d) => ({ gu: d.gu, dong: d.dong, code: d.code, kx: Number(d.kx), ky: Number(d.ky), cx: d.sx / d.n, cy: d.sy / d.n, n: d.n, h: d.h }))
  .sort((a, b) => a.code.localeCompare(b.code));
fs.writeFileSync(outPath, JSON.stringify({ step, points: points.length, failed, dongs: list }, null, 1));
console.log(`끝: 서울 법정동 ${list.length}곳, 실패 ${failed}`);
const byGu = {};
for (const d of list) byGu[d.gu] = (byGu[d.gu] || 0) + 1;
console.log(Object.entries(byGu).map(([g, c]) => `${g} ${c}`).join(', '));
