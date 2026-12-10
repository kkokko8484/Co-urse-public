// 대한민국 구석구석 '운전자 음식점 검색 순위' 전국 시·군·구 받기 (서울 빼고)
// 사이트 화면이 부르는 같은 요청(POST /call, cmd=AREA_CHART_LIST)을 한 번에 하나씩 천천히 보낸다.
// 사용: node collect_chart.mjs <out dir>
// 결과: <out dir>/<시도 키>/<시군구 코드>.json  = {"code","sido","gu","views":{종류:{"L":[…],"V":[…]}}}
//   줄 형식은 서울과 같다: '순위|차트 업종|이름|도로명 주소'
import fs from 'node:fs';
import path from 'node:path';

const [, , outDir] = process.argv;

// 시군구 코드 앞 두 자리 → [사이트의 시도 이름, 파일 키, 주소 앞 약칭]
// 광주(29)·전남(46)은 사이트에서 '전남광주통합특별시'로 묶여 있고 주소도 '전남광주'로 나온다. 12로 시작하는 같은 곳 코드는 건너뛴다.
export const SIDO = {
  26: ['부산광역시', 'busan', '부산'],
  27: ['대구광역시', 'daegu', '대구'],
  28: ['인천광역시', 'incheon', '인천'],
  29: ['전남광주통합특별시', 'gwangju', '광주'],
  30: ['대전광역시', 'daejeon', '대전'],
  31: ['울산광역시', 'ulsan', '울산'],
  36: ['세종특별자치시', 'sejong', '세종'],
  41: ['경기도', 'gyeonggi', '경기'],
  43: ['충청북도', 'chungbuk', '충북'],
  44: ['충청남도', 'chungnam', '충남'],
  46: ['전남광주통합특별시', 'jeonnam', '전남'],
  47: ['경상북도', 'gyeongbuk', '경북'],
  48: ['경상남도', 'gyeongnam', '경남'],
  50: ['제주특별자치도', 'jeju', '제주'],
  51: ['강원특별자치도', 'gangwon', '강원'],
  52: ['전북특별자치도', 'jeonbuk', '전북'],
};

// 사이트의 전체 시군구 코드 목록 (2026-12-09 페이지의 selectSggCds)
const CODES = `41820 11680 11740 51150 11305 11500 26440 46810 12780 28710 48310 48880 28290 47290 47130 44250 28245 47830 48820 51820 41281 41285 41287 52790 46770 12740 46720 12720 44150 41290 11620 41210 12330 29200 46230 12190 41610 11215 43760 12730 46730 11530 41310 47190 52130 27720 41410 44710 26410 11545 26710 52210 47150 41570 48250 12170 46170 31140 29155 27200 26290 12270 28200 41360 52190 48840 11350 44230 43800 27290 27710 46710 12710 44270 30230 11320 29110 30110 27140 31170 12210 26170 11230 41250 26260 11590 51170 11440 46110 12110 12810 46840 52730 47280 28177 48270 44180 46780 12750 43720 47920 26230 52800 44760 41194 41196 41192 28237 12300 27230 31200 26320 29170 26530 48240 26380 48860 51230 47250 27170 30170 12240 26140 29140 50130 11410 44210 44770 11650 28260 41135 41131 41133 11200 11290 47840 36110 51210 11710 27260 26500 41113 41117 41111 41115 52770 46150 12150 41390 12870 46910 44200 47170 41273 41271 41550 41173 41171 51800 48330 51830 41630 11470 41830 46130 12130 41670 28185 26470 41800 46870 12830 47770 26200 43740 11560 12800 46830 47760 51750 28110 47210 47230 44810 47900 41370 43730 28720 46890 12850 52710 11170 41463 41465 41461 47940 31710 47930 51130 30200 11380 43770 48720 47730 41430 41150 41500 52140 51810 52750 46880 12840 52740 12770 46800 52113 52111 51770 52180 28140 50110 43150 11110 31110 11140 30140 26110 27110 11260 43745 46900 12860 52720 48170 43750 48740 48125 48127 48123 48121 48129 44131 44133 51780 47820 47750 44790 43111 43112 43114 43113 51110 43130 47850 51190 44825 48220 41480 51760 41220 41650 47111 47113 41450 48850 48730 48870 12820 46860 48890 46820 12790 26350 44800 51720 41590 41597 41591 41595 41593 46790 12760 51790 51730`.split(/\s+/);

const KINDS = { 전체: [], 한식: ['korean'], 외국식: ['country'], '카페&베이커리': ['bakery'], 기타: ['etc'] };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function chart(ctpvNm, code, categories, type) {
  const body = new URLSearchParams({ cmd: 'AREA_CHART_LIST', ctpvNm, sggCds: JSON.stringify([code]), categories: JSON.stringify(categories), type: String(type) });
  for (let attempt = 0; attempt < 4; attempt++) {
    try {
      const res = await fetch('https://korean.visitkorea.or.kr/call', {
        method: 'POST',
        body,
        headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', 'X-Requested-With': 'XMLHttpRequest', Referer: 'https://korean.visitkorea.or.kr/main/area_chart.do' },
      });
      if (res.ok) return (await res.json()).body?.chartList ?? [];
    } catch {}
    await sleep(1500 * (attempt + 1));
  }
  throw new Error(`실패 ${code} ${categories} ${type}`);
}

// 주소 '경기 수원시 장안구 …' → 카카오 region_2depth_name과 같은 '수원시 장안구'
export function districtOf(addr) {
  const t = addr.trim().split(/\s+/);
  if (t.length < 2) return '';
  if (/[시군구]$/.test(t[1])) {
    if (t[1].endsWith('시') && t[2] && /구$/.test(t[2])) return `${t[1]} ${t[2]}`;
    return t[1];
  }
  return '';
}

const codes = CODES.filter((c) => SIDO[c.slice(0, 2)]);
console.log(`시군구 ${codes.length}곳`);
let done = 0;
for (const code of codes) {
  const [ctpvNm, key, short] = SIDO[code.slice(0, 2)];
  const file = path.join(outDir, key, `${code}.json`);
  if (fs.existsSync(file)) { done++; continue; }
  const views = {};
  const counts = {};
  for (const [kind, cats] of Object.entries(KINDS)) {
    views[kind] = {};
    for (const [who, type] of [['L', 1], ['V', 2]]) {
      const list = await chart(ctpvNm, code, cats, type);
      views[kind][who] = list.map((item, i) => {
        const addr = (item.ROAD_NM_ADDR || '').trim().replace(/^전남광주\s/, `${short} `);
        const d = districtOf(addr);
        if (d) counts[d] = (counts[d] || 0) + 1;
        return [i + 1, item.SE_CD || '', (item.ENT_NM1 || '').trim(), addr].join('|');
      });
      await sleep(250);
    }
  }
  // 이 코드의 시군구 이름: 목록 주소에서 가장 많이 나온 이름 (세종은 시군구가 없다)
  const gu = key === 'sejong' ? '' : Object.entries(counts).sort((a, b) => b[1] - a[1])[0]?.[0] ?? '';
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify({ code, sido: key, gu, views }));
  done++;
  if (done % 10 === 0) console.log(`${done}/${codes.length} ${short} ${gu}`);
}
console.log('끝');
