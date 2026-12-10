// 도심 작은 법정동 보충: 좁은 범위를 촘촘한 격자로 다시 훑어 기존 목록에 합친다 (읽기만)
// 사용: node dong_grid_dense.mjs <dart_defines.json> <in.json> <out.json> <step> <s> <n> <w> <e>
import fs from 'node:fs';
const [, , definesPath, inPath, outPath, stepArg, s, n, w, e] = process.argv;
const key = JSON.parse(fs.readFileSync(definesPath, 'utf8')).KAKAO_REST_API_KEY;
const headers = { Authorization: `KakaoAK ${key}` };
const step = Number(stepArg);
const box = { s: Number(s), n: Number(n), w: Number(w), e: Number(e) };
const prev = JSON.parse(fs.readFileSync(inPath, 'utf8'));
const dongs = new Map(prev.dongs.map((d) => [`${d.gu} ${d.dong}`, d]));
const before = dongs.size;
const dLat = step / 111320;
const dLng = step / (111320 * Math.cos((37.565 * Math.PI) / 180));
const points = [];
for (let lat = box.s; lat <= box.n; lat += dLat) for (let lng = box.w; lng <= box.e; lng += dLng) points.push([lng, lat]);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function region(x, y) {
  for (let a = 0; a < 5; a++) {
    const res = await fetch(`https://dapi.kakao.com/v2/local/geo/coord2regioncode.json?x=${x}&y=${y}`, { headers });
    if (res.ok) return (await res.json()).documents ?? [];
    if (res.status === 400) return [];
    await sleep(500 * (a + 1));
  }
  return [];
}
let next = 0;
const added = [];
async function worker() {
  while (next < points.length) {
    const [x, y] = points[next++];
    const docs = await region(x, y);
    const b = docs.find((d) => d.region_type === 'B');
    if (!b || b.region_1depth_name !== '서울특별시') continue;
    const k = `${b.region_2depth_name} ${b.region_3depth_name}`;
    if (!dongs.has(k)) {
      dongs.set(k, { gu: b.region_2depth_name, dong: b.region_3depth_name, code: b.code, kx: Number(b.x), ky: Number(b.y), cx: x, cy: y, n: 1, h: {} });
      added.push(k);
    }
  }
}
await Promise.all(Array.from({ length: 6 }, worker));
const list = [...dongs.values()].sort((a, b) => a.code.localeCompare(b.code));
fs.writeFileSync(outPath, JSON.stringify({ ...prev, dense: [...(prev.dense || []), { step, box, points: points.length }], dongs: list }, null, 1));
console.log(`격자점 ${points.length}개, ${before} → ${list.length}곳 (+${added.length}): ${added.join(', ')}`);
