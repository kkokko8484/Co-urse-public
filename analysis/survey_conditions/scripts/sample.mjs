// 표본 가게 모으기 (2026-12-03): 서울 동네 8곳 역에서 1km 안, 카카오 정확도순 '카페'(CE7)·'맛집'(FD6) 중
// 체인(앱의 ChainStore 기준)과 코스에 안 넣는 종류를 빼고 앞에서부터 [PER]곳씩.
// 사용: node sample.mjs <dart_defines.json> <lib/services/chain_store.dart> <out sample.json>
import fs from 'node:fs';
import { loadKeys, kakaoGet, chainChecker, sleep } from './common.mjs';

const [, , definesPath, chainStorePath, outPath] = process.argv;
const { kakao } = loadKeys(definesPath);
const isChain = chainChecker(chainStorePath);
const PER = 5;

// 지난 활동 칸 실측(11/25)에 쓴 동네와 같은 곳
const stations = [
  ['성수역 2호선', '성동구'],
  ['망원역 6호선', '마포구'],
  ['혜화역 4호선', '종로구'],
  ['신사역 3호선', '강남구'],
  ['문래역 2호선', '영등포구'],
  ['서울대입구역 2호선', '관악구'],
  ['노원역 4호선', '노원구'],
  ['천호역 5호선', '강동구'],
];

// 카페 칸에 넣지 않는 카페 (키즈카페는 아이와 함께일 때만, 나머지는 놀거리·무인)
const cafeSkip = /키즈카페|스터디카페|무인카페|보드카페|만화카페|사주카페|애견카페|고양이카페|룸카페|방탈출/;
// 식사 칸에 넣지 않는 곳 (술집은 술집 칸, 간식은 식사가 아님)
const mealSkip = /술집|간식|카페/;

const out = { measuredAt: new Date().toISOString().slice(0, 10), per: PER, stations: [], places: [] };
for (const [query, gu] of stations) {
  const st = (await kakaoGet(kakao, '/v2/local/search/keyword.json', { query, category_group_code: 'SW8', size: 1 })).documents[0];
  if (!st || !st.address_name.includes(gu)) throw new Error(`역을 못 찾음: ${query} → ${st?.address_name}`);
  out.stations.push({ name: st.place_name, gu, x: st.x, y: st.y });
  for (const [kind, q, group, skip] of [
    ['카페', '카페', 'CE7', cafeSkip],
    ['식사', '맛집', 'FD6', mealSkip],
  ]) {
    const picked = [];
    for (let page = 1; page <= 3 && picked.length < PER; page++) {
      const r = await kakaoGet(kakao, '/v2/local/search/keyword.json', {
        query: q, category_group_code: group, x: st.x, y: st.y, radius: 1000, sort: 'accuracy', size: 15, page,
      });
      for (const d of r.documents ?? []) {
        if (picked.length >= PER) break;
        if (skip.test(d.category_name) || isChain(d.place_name, d.category_name)) continue;
        if (out.places.some((p) => p.id === d.id)) continue;
        picked.push({
          id: d.id, kind, station: st.place_name, name: d.place_name, category: d.category_name,
          address: d.address_name, road: d.road_address_name, phone: d.phone, x: d.x, y: d.y,
        });
      }
      if (r.meta?.is_end) break;
      await sleep(120);
    }
    out.places.push(...picked);
    console.log(`${st.place_name} ${kind} ${picked.length}곳: ${picked.map((p) => p.name).join(', ')}`);
  }
}
fs.writeFileSync(outPath, JSON.stringify(out, null, 1));
console.log(`모두 ${out.places.length}곳 → ${outPath}`);
