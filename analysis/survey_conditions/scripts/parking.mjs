// 가게 근처 주차장 (2026-12-03): 가게 자체 주차 정보 대신 쓸 수 있는지. 카카오 업종 PK6(주차장), 가게에서 300m 안.
// 사용: node parking.mjs <dart_defines.json> <sample.json> <out parking.json>
import fs from 'node:fs';
import { loadKeys, kakaoGet, sleep } from './common.mjs';

const [, , definesPath, samplePath, outPath] = process.argv;
const { kakao } = loadKeys(definesPath);
const sample = JSON.parse(fs.readFileSync(samplePath, 'utf8'));

const results = [];
for (const p of sample.places) {
  const r = await kakaoGet(kakao, '/v2/local/search/category.json', {
    category_group_code: 'PK6', x: p.x, y: p.y, radius: 300, sort: 'distance', size: 15,
  });
  const docs = r.documents ?? [];
  const pub = docs.filter((d) => /공영/.test(d.place_name) || /공영/.test(d.category_name));
  results.push({
    id: p.id, kind: p.kind, name: p.name, station: p.station,
    lots: r.meta?.total_count ?? docs.length,
    nearest: docs[0] ? Number(docs[0].distance) : null,
    nearestName: docs[0]?.place_name ?? null,
    publicLots: pub.length,
    nearestPublic: pub[0] ? Number(pub[0].distance) : null,
  });
  await sleep(80);
}
const n = results.length;
const within = (m) => results.filter((r) => r.nearest != null && r.nearest <= m).length;
const pubWithin = (m) => results.filter((r) => r.nearestPublic != null && r.nearestPublic <= m).length;
console.log(`가게 ${n}곳: 주차장 100m 안 ${within(100)}, 200m 안 ${within(200)}, 300m 안 ${within(300)} / 이름에 '공영'이 있는 주차장 300m 안 ${pubWithin(300)}`);
for (const st of [...new Set(results.map((r) => r.station))]) {
  const rs = results.filter((r) => r.station === st);
  console.log(`  ${st}: 300m 안 주차장 있는 가게 ${rs.filter((r) => r.nearest != null).length}/${rs.length}, 가장 가까운 주차장 가운데값 ${rs.map((r) => r.nearest ?? 999).sort((a, b) => a - b)[Math.floor(rs.length / 2)]}m`);
}
fs.writeFileSync(outPath, JSON.stringify({ measuredAt: new Date().toISOString(), results }, null, 1));
