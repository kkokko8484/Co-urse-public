// 체인(프랜차이즈) 판단: build_verified.mjs(서울)·build_region.mjs(전국)이 같이 쓴다. 앱 lib/services/chain_store.dart와 같은 기준.
import fs from 'node:fs';

export const MIN_CHAIN_STORES = 30;
const norm = (s) => (s || '').replace(/\s/g, '');
const squash = (s) => norm(s).toLowerCase();

// 카카오 음식점 분류 중 '보통 이름' (이 밖의 끝단은 브랜드로 본다). 앱 ChainStore._generic과 같다.
export const GENERIC = new Set(`음식점 한식 중식 일식 양식 분식 카페 간식 술집 뷔페 패스트푸드 치킨 아시아음식 퓨전요리 패밀리레스토랑 샤브샤브 도시락
육류,고기 고기 갈비 삼겹살 곱창,막창 곱창 막창 대창 소고기구이 돼지고기구이 양꼬치 양갈비 닭요리 닭강정 닭발 오리 족발,보쌈 족발 보쌈 닭갈비 찜닭 불고기 떡갈비 육회
국수 칼국수 냉면 막국수 국밥 설렁탕 곰탕 해장국 감자탕 순대 찌개,전골 수제비 죽 삼계탕 추어 순두부 두부 두부전문점 돼지국밥 순대국 콩나물국밥
해물,생선 회 생선회 횟집 조개 게,대게 장어 아구 복어 매운탕 생선구이 굴,전복 낙지 쭈꾸미 해물찜 아귀찜
한정식 쌈밥 비빔밥 백반,가정식 기사식당 주먹밥 김밥 떡볶이 만두 라면 수육 보리밥 쌈 국,탕 전,빈대떡
중국요리 마라탕 딤섬 훠궈 퓨전중식 퓨전한식
일식집 초밥,롤 돈까스,우동 일본식라면 이자카야 철판요리 카레 오뎅,꼬치 덮밥 우동 돈까스 라멘 규동 오마카세 스시
이탈리안 피자 스테이크,립 햄버거 샌드위치 멕시칸,브라질 프랑스음식 스페인음식 브런치 파스타
베트남음식 태국음식 인도음식 터키음식 중동음식 동남아음식 쌀국수
호프,요리주점 실내포차 실내포장마차 포장마차 와인바 칵테일바 일본식주점 오뎅바 전통주점 막걸리
커피전문점 제과,베이커리 베이커리 디저트카페 테마카페 북카페 갤러리카페 키즈카페 애견카페 고양이카페 만화카페 전통찻집 다방 차 무인카페 스터디카페 보드카페 사주카페 과일,주스전문점 베이글 케이크전문 떡카페
아이스크림 떡,한과 도넛 와플 초콜릿 빙수 토스트 핫도그
한식뷔페 해산물뷔페 푸드코트 샐러드 불고기,두루치기 식품판매 식품가공,제조 주차장`.split(/\s+/).filter(Boolean));
// 잘 알려진 큰 프랜차이즈 (전국 30곳 이상). 앱 ChainStore._known과 같다.
export const KNOWN_CHAINS = `스타벅스 투썸플레이스 이디야 메가커피 메가MGC 컴포즈커피 빽다방 파스쿠찌 할리스 엔제리너스
커피빈 폴바셋 탐앤탐스 드롭탑 테라로사 더벤티 매머드커피 커피에반하다 공차 설빙 배스킨라빈스 던킨 크리스피크림 파리바게뜨 뚜레쥬르
맥도날드 버거킹 롯데리아 KFC 맘스터치 노브랜드버거 프랭크버거 서브웨이 도미노피자 피자헛 미스터피자 아웃백 VIPS 빕스 애슐리 매드포갈릭 쿠우쿠우
바르미 소담촌 채선당 샤브올데이 등촌샤브 샤브20 샤브향
바른치킨 교촌치킨 BBQ BHC 굽네치킨 처갓집 네네치킨 깐부치킨 60계치킨
본죽 본도시락 김가네 바르다김선생 고봉민김밥 김밥천국 신전떡볶이 엽기떡볶이 두끼 이삭토스트
한촌설렁탕 명륜진사갈비 원할머니 놀부 새마을식당 백채김치찌개 홍콩반점 역전우동 한솥 투파인드피터 짬뽕지존
역전할머니맥주 생활맥주 봉구비어 한신포차`.split(/\s+/).filter(Boolean);

/** brand_store_counts.json → {브랜드(공백 빼고 소문자): 매장 수} */
export function loadCounts(countsPath) {
  const counts = {};
  if (!countsPath) return counts;
  for (const [brand, v] of Object.entries(JSON.parse(fs.readFileSync(countsPath, 'utf8')).brands)) {
    if (!v.error && v.matched > 0) counts[squash(brand)] = v.matched;
  }
  return counts;
}

export function brandOf(name, category) {
  const sq = squash(name);
  if (!sq) return null;
  const first = name.trim().split(/\s+/)[0];
  for (const known of KNOWN_CHAINS) {
    if (!sq.startsWith(squash(known))) continue;
    // 두 글자 브랜드(본죽)는 이름 첫 낱말이 그 브랜드뿐이거나 뒤에 한글이 아닌 글자가 붙을 때만
    if (known.length >= 3 || first === known) return { name: known, known: true };
    if (first.length > known.length && !/[가-힣]/.test(first[known.length])) return { name: known, known: true };
  }
  const leaf = (category || '').split('>').pop().trim();
  const b = squash(leaf);
  if (b.length >= 2 && !GENERIC.has(leaf) && sq.includes(b)) return { name: leaf, known: false };
  if (name.includes('직영점')) {
    const words = name.trim().split(/\s+/);
    const head = words.length > 1 ? words.slice(0, -1).join(' ') : name.replace('직영점', '').trim();
    if (squash(head).length >= 2) return { name: head, known: false };
  }
  return null;
}

/** 가게 목록에 p.chain을 채우고, 매장이 적어 남긴 브랜드를 돌려준다 */
export function classifyChains(list, counts) {
  const bigBrands = new Set();
  const smallBrands = {};
  for (const p of list) {
    if (/(^|\s)DT(\s|점|$)|드라이브/.test(p.name + ' ' + (p.kakaoName || ''))) { p.chain = 'drive-thru'; continue; }
    const b = brandOf(p.name, p.kakaoCat) ?? (p.kakaoName ? brandOf(p.kakaoName, p.kakaoCat) : null);
    if (!b) continue;
    if (b.known) { p.chain = `name:${b.name}`; continue; }
    const c = counts[squash(b.name)];
    if (c == null || c >= MIN_CHAIN_STORES) {
      p.chain = `brand:${b.name}`;
      bigBrands.add(squash(b.name));
    } else {
      (smallBrands[b.name] ??= { stores: c, places: [] }).places.push(p.name);
    }
  }
  // 카카오에서 못 맞춘 가게: 큰 브랜드 이름으로 시작하면 체인
  for (const p of list) {
    if (p.chain || p.kakaoId) continue;
    const n = squash(p.name);
    const hit = [...bigBrands].find((b) => b.length >= 3 && n.startsWith(b));
    if (hit) p.chain = `brand:${hit}`;
  }
  return smallBrands;
}
