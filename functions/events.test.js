const test = require('node:test');
const assert = require('node:assert');
const ev = require('./events');

// 2026-11-17 (화) 오전 9시 한국 시각 = 00:00 UTC
const NOW = new Date('2026-11-17T00:00:00Z');

// 서울시 문화행사 정보 실제 응답에서 가져온 행 (2026-11-17, sample 키)
const seoulRow = {
  CODENAME: '무용',
  GUNAME: '서초구',
  TITLE: '앰비규어스댄스컴퍼니 [세 개의 심장]',
  DATE: '2027-02-12~2027-02-28',
  PLACE: '한전아트센터',
  USE_FEE: 'R 90,000원 / S 70,000원 /  A 50,000원',
  ORG_LINK: 'https://www.instagram.com/amdaco/',
  MAIN_IMG: 'https://culture.seoul.go.kr/cmmn/file/getImage.do?atchFileId=1db4377bc0b24023b4d72b619619b7e5&thumb=Y',
  STRTDATE: '2027-02-12 00:00:00.0',
  END_DATE: '2027-02-28 00:00:00.0',
  LOT: '127.028078834421',
  LAT: '37.4856046634033',
  IS_FREE: '유료',
  HMPG_ADDR: 'https://culture.seoul.go.kr/culture/culture/cultureEvent/view.do?cultcode=160198&menuNo=200008',
  PRO_TIME: '금요일 19:30, 토·일요일 15:00',
};

const tourItem = {
  addr1: '서울특별시 종로구 사직로 161',
  addr2: '(세종로)',
  contentid: '2786391',
  contenttypeid: '15',
  eventstartdate: '20261115',
  eventenddate: '20261123',
  firstimage: 'http://tong.visitkorea.or.kr/cms/resource/77/3001977_image2_1.jpg',
  firstimage2: 'http://tong.visitkorea.or.kr/cms/resource/77/3001977_image3_1.jpg',
  mapx: '126.9769930325',
  mapy: '37.5788222356',
  lclsSystm2: 'EV01',
  title: '경복궁 가을 야간 특별관람',
};

function fakeFetch(handler) {
  const calls = [];
  const fn = async (url) => {
    calls.push(url);
    const {status = 200, body} = handler(url, calls.length);
    const text = typeof body === 'string' ? body : JSON.stringify(body);
    return {ok: status < 400, status, text: async () => text};
  };
  fn.calls = calls;
  return fn;
}

const tourResponse = (items, totalCount = Array.isArray(items) ? items.length : 1) => ({
  response: {
    header: {resultCode: '0000', resultMsg: 'OK'},
    body: {items: items === '' ? '' : {item: items}, numOfRows: 500, pageNo: 1, totalCount},
  },
});

test('날짜: 한국 날짜와 더하기, 두 형식 읽기', () => {
  assert.strictEqual(ev.kstDate(NOW), '2026-11-17');
  assert.strictEqual(ev.kstDate(new Date('2026-11-17T15:30:00Z')), '2026-11-18'); // 한국은 이미 다음 날 00:30
  assert.strictEqual(ev.addDays('2026-11-17', 6), '2026-11-23');
  assert.strictEqual(ev.addDays('2026-03-01', -1), '2026-02-28');
  assert.strictEqual(ev.toDate('20261115'), '2026-11-15');
  assert.strictEqual(ev.toDate('2027-02-12 00:00:00.0'), '2027-02-12');
  assert.strictEqual(ev.toDate(''), '');
});

test('서울: LAT=위도, LOT=경도, 링크·요금·시간·사진', () => {
  const e = ev.normalizeSeoul(seoulRow);
  assert.strictEqual(e.id, 'seoul_160198');
  assert.strictEqual(e.kind, '공연');
  assert.strictEqual(e.place, '한전아트센터');
  assert.strictEqual(e.area, '서울 서초구');
  assert.strictEqual(e.start, '2027-02-12');
  assert.strictEqual(e.end, '2027-02-28');
  assert.ok(Math.abs(e.lat - 37.4856) < 0.001 && Math.abs(e.lng - 127.0281) < 0.001);
  assert.strictEqual(e.free, false);
  assert.strictEqual(e.fee, 'R 90,000원 / S 70,000원 / A 50,000원'); // 겹친 공백은 하나로
  assert.strictEqual(e.time, seoulRow.PRO_TIME);
  assert.ok(e.link.includes('cultcode=160198'));
  assert.ok(e.img.startsWith('https://'));
});

test('서울: 좌표가 바뀌어 오면 바로잡고, 무료 표시, 교육/체험은 뺀다', () => {
  const swapped = ev.normalizeSeoul({...seoulRow, LAT: '127.02', LOT: '37.48', IS_FREE: '무료'});
  assert.ok(swapped.lat < 40 && swapped.lng > 120);
  assert.strictEqual(swapped.fee, '무료');
  assert.strictEqual(ev.normalizeSeoul({...seoulRow, CODENAME: '교육/체험'}), null);
  assert.strictEqual(ev.seoulKind('전시/미술'), '전시');
  assert.strictEqual(ev.seoulKind('축제-문화/예술'), '축제');
  assert.strictEqual(ev.seoulKind('기타'), '행사');
});

test('TourAPI: 응답 읽기 (여러 개, 하나, 없음, 오류)', () => {
  assert.strictEqual(ev.tourBody(tourResponse([tourItem, tourItem])).items.length, 2);
  assert.strictEqual(ev.tourBody(tourResponse(tourItem)).items.length, 1); // 하나면 객체로 온다
  assert.deepStrictEqual(ev.tourBody(tourResponse('', 0)).items, []); // 없으면 ''
  assert.throws(
    () => ev.tourBody({response: {header: {resultCode: '30', resultMsg: 'SERVICE_KEY_IS_NOT_REGISTERED_ERROR'}}}),
    /30/,
  );
});

test('TourAPI: 행사 하나 정리 (경도=mapx, 위도=mapy, 사진 https, 지역 줄임)', () => {
  const e = ev.normalizeTour(tourItem);
  assert.strictEqual(e.id, 'tour_2786391');
  assert.strictEqual(e.kind, '축제');
  assert.strictEqual(e.start, '2026-11-15');
  assert.strictEqual(e.end, '2026-11-23');
  assert.ok(Math.abs(e.lat - 37.5788) < 0.001 && Math.abs(e.lng - 126.977) < 0.001);
  assert.ok(e.img.startsWith('https://tong.visitkorea.or.kr/'));
  assert.strictEqual(e.area, '서울 종로구');
  assert.strictEqual(ev.shortArea('경상북도 경주시 첨성로'), '경북 경주시');
  assert.strictEqual(ev.shortArea('강원특별자치도 춘천시'), '강원 춘천시');
  assert.strictEqual(ev.shortArea('경기도 수원시'), '경기 수원시');
});

test('TourAPI: 인증키는 인코딩·디코딩 어느 쪽이든 한 번만 인코딩', () => {
  assert.strictEqual(ev.encodeServiceKey('ab+c/d=='), 'ab%2Bc%2Fd%3D%3D');
  assert.strictEqual(ev.encodeServiceKey('ab%2Bc%2Fd%3D%3D'), 'ab%2Bc%2Fd%3D%3D');
  const url = ev.tourUrl('k', {eventStartDate: '20260918', pageNo: 2, numOfRows: 500});
  assert.ok(url.includes('/KorService2/searchFestival2?') && url.includes('_type=json') && url.includes('pageNo=2'));
});

test('이번 주에 걸친 행사만, 좌표 없는 것 빼기', () => {
  const today = '2026-11-17';
  const weekEnd = '2026-11-23';
  const base = {title: 't', lat: 37.5, lng: 127};
  assert.ok(ev.overlapsWeek({...base, start: '2026-11-01', end: '2026-11-17'}, today, weekEnd)); // 오늘 끝남
  assert.ok(ev.overlapsWeek({...base, start: '2026-11-23', end: '2026-12-01'}, today, weekEnd)); // 일요일 시작
  assert.ok(!ev.overlapsWeek({...base, start: '2026-11-01', end: '2026-11-16'}, today, weekEnd)); // 어제 끝남
  assert.ok(!ev.overlapsWeek({...base, start: '2026-11-24', end: '2026-11-30'}, today, weekEnd)); // 다음 주
  assert.ok(!ev.usable({...base, start: today, lat: 0, lng: 0}));
});

test('같은 행사가 두 출처에 있으면 서울 쪽 하나만', () => {
  const tour = {...ev.normalizeTour(tourItem)};
  const seoul = {...ev.normalizeSeoul(seoulRow), title: '경복궁 가을 야간 특별관람', lat: tour.lat + 0.001, lng: tour.lng};
  const far = {...tour, id: 'tour_far', lat: tour.lat + 0.1};
  const kept = ev.dedupe([tour, seoul, far]);
  assert.strictEqual(kept.length, 2);
  assert.ok(kept.some((e) => e.src === 'seoul'));
  assert.ok(kept.some((e) => e.id === 'tour_far'));
});

test('칸 나누기: 0.1도 칸, 사진 있는 것·곧 끝나는 것부터', () => {
  assert.strictEqual(ev.cellId(37.5788, 126.977), 'c375_1269');
  const a = {id: 'a', lat: 37.51, lng: 126.91, img: '', end: '2026-11-18'};
  const b = {id: 'b', lat: 37.52, lng: 126.92, img: 'x', end: '2026-11-30'};
  const c = {id: 'c', lat: 37.53, lng: 126.93, img: 'x', end: '2026-11-19'};
  const cells = ev.groupByCell([a, b, c], 2);
  assert.deepStrictEqual(cells.get('c375_1269').map((e) => e.id), ['c', 'b']);
});

test('모으기: 두 출처를 합쳐 이번 주 것만, 한쪽이 실패해도 계속', async () => {
  const thisWeekSeoul = {...seoulRow, STRTDATE: '2026-11-10 00:00:00.0', END_DATE: '2026-11-20 00:00:00.0'};
  const pastSeoul = {...seoulRow, HMPG_ADDR: 'https://x/view.do?cultcode=1', STRTDATE: '2026-01-01 00:00:00.0', END_DATE: '2026-01-02 00:00:00.0'};
  const fetchFn = fakeFetch((url) => {
    if (url.includes('openapi.seoul.go.kr')) {
      return {body: {culturalEventInfo: {list_total_count: 2, RESULT: {CODE: 'INFO-000'}, row: [thisWeekSeoul, pastSeoul]}}};
    }
    return {body: '<OpenAPI_ServiceResponse><returnAuthMsg>SERVICE_KEY_IS_NOT_REGISTERED_ERROR</returnAuthMsg></OpenAPI_ServiceResponse>'};
  });
  const result = await ev.collectEvents({tourKey: 'bad', seoulKey: 'key', now: NOW, fetchFn});
  assert.strictEqual(result.today, '2026-11-17');
  assert.strictEqual(result.weekEnd, '2026-11-23');
  assert.deepStrictEqual(result.events.map((e) => e.id), ['seoul_160198']);
  assert.strictEqual(result.errors.length, 1);
  assert.match(result.errors[0], /TourAPI.*SERVICE_KEY/);
  assert.ok(fetchFn.calls[0].includes('eventStartDate=20260918')); // 두 달 전부터
});

test('모으기: 키가 none이면 그 출처는 부르지 않는다', async () => {
  const fetchFn = fakeFetch(() => ({body: tourResponse([tourItem])}));
  const result = await ev.collectEvents({tourKey: 'key', seoulKey: 'none', now: NOW, fetchFn});
  assert.strictEqual(fetchFn.calls.length, 1);
  assert.deepStrictEqual(result.events.map((e) => e.id), ['tour_2786391']);
});

test('서울: 반년 전에 시작한 행사만 남은 쪽이 나오면 그만 받는다', async () => {
  const old = {...seoulRow, STRTDATE: '2025-01-01 00:00:00.0', END_DATE: '2025-01-02 00:00:00.0'};
  const fetchFn = fakeFetch(() => ({
    body: {culturalEventInfo: {list_total_count: 5000, RESULT: {CODE: 'INFO-000'}, row: [old, old]}},
  }));
  const rows = await ev.fetchSeoul('key', '2026-11-17', fetchFn, {pageSize: 2});
  assert.strictEqual(fetchFn.calls.length, 1);
  assert.strictEqual(rows.length, 2);
});
