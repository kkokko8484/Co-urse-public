// 서울 밖 주요 동네 표 만들기 → lib/data/korea_areas.dart 의 otherAreas
// 각 지역에서 약속 장소로 많이 쓰는 번화가·카페거리·관광지를 골라, 카카오 키워드 검색 첫 결과의 좌표와 시군구를 쓴다.
// 사용: node make_areas.mjs <dart_defines.json> > areas.json
import fs from 'node:fs';

const key = JSON.parse(fs.readFileSync(process.argv[2], 'utf8')).KAKAO_REST_API_KEY;

// [권역, 도시(화면 표시), 짧은 이름, 카카오 검색어, 합친 이름들]
const AREAS = [
  // 경기·인천
  ['gyeonggiIncheon', '인천', '송도', '송도센트럴파크', ['송도국제도시']],
  ['gyeonggiIncheon', '인천', '개항장·차이나타운', '인천차이나타운', ['차이나타운', '신포동', '개항장']],
  ['gyeonggiIncheon', '인천', '월미도', '월미도', []],
  ['gyeonggiIncheon', '인천', '부평역', '부평역 1호선', ['부평']],
  ['gyeonggiIncheon', '인천', '구월동', '인천터미널역', ['인천터미널', '로데오거리']],
  ['gyeonggiIncheon', '인천', '청라', '청라호수공원', []],
  ['gyeonggiIncheon', '수원', '행궁동', '수원 행궁동', ['행리단길', '화성행궁']],
  ['gyeonggiIncheon', '수원', '수원역', '수원역 1호선', []],
  ['gyeonggiIncheon', '수원', '인계동', '수원 인계동 나혜석거리', ['나혜석거리']],
  ['gyeonggiIncheon', '수원', '광교', '광교호수공원', ['광교중앙역']],
  ['gyeonggiIncheon', '성남', '판교', '판교역 신분당선', ['판교역']],
  ['gyeonggiIncheon', '성남', '서현역', '서현역 수인분당선', ['서현']],
  ['gyeonggiIncheon', '성남', '정자동 카페거리', '정자역 신분당선', ['정자동', '정자역']],
  ['gyeonggiIncheon', '용인', '보정동 카페거리', '보정동카페거리', ['보정동']],
  ['gyeonggiIncheon', '고양', '일산 라페스타', '라페스타', ['정발산역', '웨스턴돔']],
  ['gyeonggiIncheon', '고양', '일산호수공원', '일산호수공원', ['킨텍스']],
  ['gyeonggiIncheon', '파주', '헤이리마을', '헤이리예술마을', ['헤이리']],
  ['gyeonggiIncheon', '안양', '범계역', '범계역 4호선', ['범계']],
  ['gyeonggiIncheon', '부천', '부천역', '부천역 1호선', []],
  ['gyeonggiIncheon', '의정부', '의정부역', '의정부역 1호선', []],
  ['gyeonggiIncheon', '하남', '미사', '미사역 5호선', ['미사경정공원']],
  ['gyeonggiIncheon', '화성', '동탄호수공원', '동탄호수공원', ['동탄']],
  ['gyeonggiIncheon', '안산', '안산 중앙역', '중앙역 4호선 안산', ['중앙동']],
  ['gyeonggiIncheon', '평택', '평택역', '평택역 1호선', []],
  ['gyeonggiIncheon', '남양주', '별내 카페거리', '별내카페거리', ['별내']],
  ['gyeonggiIncheon', '가평', '가평·자라섬', '자라섬', ['가평']],
  // 강원
  ['gangwon', '춘천', '춘천 명동', '춘천 명동', ['명동닭갈비골목']],
  ['gangwon', '춘천', '육림고개', '육림고개', []],
  ['gangwon', '강릉', '안목해변', '강릉 안목해변', ['안목 커피거리']],
  ['gangwon', '강릉', '강릉 중앙시장', '강릉중앙시장', ['월화거리']],
  ['gangwon', '속초', '속초 중앙시장', '속초관광수산시장', ['속초중앙시장']],
  ['gangwon', '원주', '원주 문화의거리', '원주 문화의거리', ['원주 중앙시장']],
  ['gangwon', '양양', '서피비치', '양양 서피비치', ['양양']],
  // 대전·세종·충청
  ['chungcheong', '대전', '은행동', '으능정이문화의거리', ['으능정이', '성심당']],
  ['chungcheong', '대전', '둔산동', '갤러리아백화점 타임월드점', ['타임월드']],
  ['chungcheong', '대전', '궁동', '대전 궁동', ['충남대']],
  ['chungcheong', '대전', '소제동', '대전 소제동', []],
  ['chungcheong', '세종', '세종 나성동', '어반아트리움', ['나성동']],
  ['chungcheong', '청주', '성안길', '청주 성안길', []],
  ['chungcheong', '청주', '율량동', '청주 율량동', []],
  ['chungcheong', '천안', '신부동', '천안종합버스터미널', ['천안터미널']],
  ['chungcheong', '천안', '불당동', '천안 불당동', []],
  ['chungcheong', '공주', '공주 제민천', '공주 제민천', ['공산성']],
  ['chungcheong', '아산', '온양온천역', '온양온천역', ['온양']],
  // 광주·전라
  ['honam', '광주', '충장로', '광주 충장로', ['금남로', '동명동']],
  ['honam', '광주', '양림동', '양림동 펭귄마을', []],
  ['honam', '광주', '상무지구', '광주 상무지구', []],
  ['honam', '광주', '첨단지구', '광주 첨단지구', []],
  ['honam', '전주', '전주 한옥마을', '전주한옥마을', ['한옥마을']],
  ['honam', '전주', '객리단길', '전주 객리단길', ['객사']],
  ['honam', '여수', '여수 이순신광장', '이순신광장 여수', ['낭만포차']],
  ['honam', '순천', '순천만국가정원', '순천만국가정원', []],
  ['honam', '군산', '군산 근대역사거리', '군산근대역사박물관', ['초원사진관']],
  ['honam', '목포', '목포 원도심', '목포근대역사관', []],
  // 대구·경북
  ['daeguGyeongbuk', '대구', '동성로', '대구 동성로', ['반월당', '중앙로']],
  ['daeguGyeongbuk', '대구', '김광석길', '김광석다시그리기길', ['방천시장']],
  ['daeguGyeongbuk', '대구', '수성못', '수성못', []],
  ['daeguGyeongbuk', '대구', '앞산 카페거리', '앞산카페거리', ['앞산']],
  ['daeguGyeongbuk', '대구', '동대구역', '동대구역', []],
  ['daeguGyeongbuk', '경주', '황리단길', '황리단길', ['대릉원']],
  ['daeguGyeongbuk', '경주', '보문단지', '보문관광단지', ['보문호']],
  ['daeguGyeongbuk', '포항', '영일대', '영일대해수욕장', []],
  ['daeguGyeongbuk', '안동', '안동 구시장', '안동구시장', ['월영교']],
  ['daeguGyeongbuk', '구미', '금리단길', '구미 금리단길', []],
  // 부산·울산·경남
  ['busanGyeongnam', '부산', '서면', '서면역 1호선', []],
  ['busanGyeongnam', '부산', '전포 카페거리', '전포카페거리', ['전리단길']],
  ['busanGyeongnam', '부산', '해운대', '해운대해수욕장', ['해리단길']],
  ['busanGyeongnam', '부산', '광안리', '광안리해수욕장', ['광안대교']],
  ['busanGyeongnam', '부산', '남포동', '비프광장', ['광복로', '자갈치', 'BIFF광장']],
  ['busanGyeongnam', '부산', '센텀시티', '센텀시티역', ['벡스코']],
  ['busanGyeongnam', '부산', '부산대', '부산대역', []],
  ['busanGyeongnam', '부산', '경성대·부경대', '경성대부경대역', []],
  ['busanGyeongnam', '부산', '흰여울마을', '흰여울문화마을', ['영도']],
  ['busanGyeongnam', '부산', '기장 오시리아', '오시리아역', ['기장']],
  ['busanGyeongnam', '부산', '송정', '부산 송정해수욕장', []],
  ['busanGyeongnam', '울산', '울산 삼산동', '울산 삼산동', []],
  ['busanGyeongnam', '울산', '울산 성남동', '울산 젊음의거리', ['성남동']],
  ['busanGyeongnam', '창원', '상남동', '창원 상남동', []],
  ['busanGyeongnam', '창원', '창원 가로수길', '창원 가로수길', []],
  ['busanGyeongnam', '진주', '진주성', '진주성', []],
  ['busanGyeongnam', '김해', '봉리단길', '김해 봉리단길', ['봉황동']],
  ['busanGyeongnam', '통영', '통영 강구안', '통영 강구안', ['동피랑']],
  // 제주
  ['jeju', '제주', '신제주', '누웨마루거리', ['노형', '연동']],
  ['jeju', '제주', '제주 구도심', '제주 동문시장', ['동문시장', '탑동']],
  ['jeju', '제주', '애월', '한담해안산책로', ['한담']],
  ['jeju', '제주', '함덕', '함덕해수욕장', []],
  ['jeju', '서귀포', '서귀포 올레시장', '서귀포매일올레시장', ['이중섭거리']],
  ['jeju', '서귀포', '성산', '성산일출봉', []],
];

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function kakao(path, params) {
  const url = new URL(`https://dapi.kakao.com${path}`);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, String(v));
  const res = await fetch(url, { headers: { Authorization: `KakaoAK ${key}` } });
  if (!res.ok) throw new Error(`${res.status} ${path}`);
  return res.json();
}

const out = [];
for (const [province, city, name, query, also] of AREAS) {
  const doc = (await kakao('/v2/local/search/keyword.json', { query, size: 1 })).documents?.[0];
  if (!doc) {
    console.error('못 찾음', query);
    continue;
  }
  const region = (await kakao('/v2/local/geo/coord2regioncode.json', { x: doc.x, y: doc.y })).documents?.find((d) => d.region_type === 'B');
  out.push({
    province,
    city,
    name,
    also,
    official: doc.place_name,
    region1: region?.region_1depth_name ?? '',
    gu: region?.region_2depth_name ?? '',
    lat: Number(Number(doc.y).toFixed(6)),
    lng: Number(Number(doc.x).toFixed(6)),
  });
  await sleep(120);
}
console.log(JSON.stringify(out, null, 1));
