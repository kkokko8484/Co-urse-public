// areas.json → lib/data/korea_areas.dart
// 사용: node to_dart.mjs areas.json ../../lib/data/korea_areas.dart
import fs from 'node:fs';

const [, , inPath, outPath] = process.argv;
const areas = JSON.parse(fs.readFileSync(inPath, 'utf8'));

// 카카오 시도 이름 → 주소 앞 약칭
const SIDO = {
  부산광역시: '부산', 대구광역시: '대구', 인천광역시: '인천', 광주광역시: '광주', 대전광역시: '대전', 울산광역시: '울산',
  세종특별자치시: '세종', 경기도: '경기', 강원특별자치도: '강원', 충청북도: '충북', 충청남도: '충남', 전북특별자치도: '전북',
  전라남도: '전남', 경상북도: '경북', 경상남도: '경남', 제주특별자치도: '제주', 전남광주통합특별시: '전남광주',
};
const q = (s) => `'${s.replace(/'/g, "\\'")}'`;

const lines = areas.map((a, i) => {
  const code = `KR${String(i + 1).padStart(3, '0')}`;
  const also = a.also.length ? `also: [${a.also.map(q).join(', ')}], ` : '';
  // 광주·전남 통합특별시는 구가 있으면 광주, 시·군이면 전남으로 적는다 (주소를 알아보기 쉽게)
  const merged = a.region1 === '전남광주통합특별시';
  const sido = merged ? (a.gu.endsWith('구') ? '광주' : '전남') : (SIDO[a.region1] ?? a.region1);
  return `  TownArea(${q(code)}, ${q(a.name)}, official: ${q(a.official)}, ${also}gu: ${q(a.gu)}, province: Province.${a.province}, city: ${q(a.city)}, sido: ${q(sido)}, lat: ${a.lat}, lng: ${a.lng}),`;
});

const out = `// 만든 파일: analysis/korea_areas/to_dart.mjs (손으로 고치지 말고 make_areas.mjs 목록을 고친 뒤 다시 만든다)
import 'seoul_areas.dart';

/// 서울 밖 주요 동네 ${areas.length}곳 (2026-12-09).
///
/// 지역마다 약속 장소로 많이 쓰는 번화가·카페거리·관광지를 골라, 카카오 키워드 검색 첫 결과의 좌표와
/// 그 점의 법정 시군구를 썼다. 동네 고르기 창·'어디까지 갈까요?'·먼 곳 한 칸 타고 가기에 쓴다.
const List<TownArea> otherAreas = [
${lines.join('\n')}
];
`;
fs.writeFileSync(outPath, out);
console.log(`${areas.length}곳`);
