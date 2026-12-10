// analysis/verified_places 결과 → 앱 자산 assets/data/verified_places_seoul.json
// 위치를 찾은 가게를 모두 넣는다. 체인(프랜차이즈)도 넣고 ch: 1로 표시한다.
// (2026-12-08 사용자 요청: 체인을 빼니 홈 순위가 1·2·4·5위처럼 비었다 → 프랜차이즈도 넣어서 구 순위 1~5위를 그대로)
// 앱이 기준 위치에서 걸어서 몇 분인지 바로 계산한다.
// 사용: node make_app_asset.mjs <seoul_places_YYYY-MM.json> <assets/data/verified_places_seoul.json>
import fs from 'node:fs';
import path from 'node:path';

const [, , inPath, outPath] = process.argv;
const src = JSON.parse(fs.readFileSync(inPath, 'utf8'));
const places = src.places
  .filter((p) => p.x != null && p.y != null)
  .map((p) => ({
    n: p.name,
    g: p.gu,
    a: p.addr,
    lat: Number(p.y.toFixed(6)),
    lng: Number(p.x.toFixed(6)),
    c: p.kakaoCat ?? '',
    cc: p.chartCat ?? '',
    k: p.kakaoId ?? '',
    // [순위가 나온 구 목록, 종류, L=현지인/V=외지인, 순위]
    r: p.ranks.map((r) => [r.gu, r.kind, r.who === 'local' ? 'L' : 'V', r.rank]),
    // 체인(프랜차이즈)이면 1 (seoul_places의 chain 값: name:·brand:·drive-thru)
    ...(p.chain ? { ch: 1 } : {}),
  }));
fs.mkdirSync(path.dirname(outPath), { recursive: true });
fs.writeFileSync(outPath, JSON.stringify({
  month: src.month,
  source: '한국관광공사 맛집차트(T맵 목적지 검색)',
  walkLimitMin: src.walkLimitMin,
  places,
}));
const chains = places.filter((p) => p.ch).length;
console.log(`${places.length}곳 (체인 ${chains}곳), ${(fs.statSync(outPath).size / 1024).toFixed(0)}KB`);
