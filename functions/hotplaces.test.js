const test = require('node:test');
const assert = require('node:assert');
const hp = require('./hotplaces');

// 2026-11-24 (화) 오전 9시 한국 시각 = 00:00 UTC
const NOW = new Date('2026-11-24T00:00:00Z');
const NOW_MS = NOW.getTime();
const DAY = 24 * 60 * 60 * 1000;

let postSeq = 0;

/** n일 전 블로그 글 (카카오 블로그 검색 응답 모양, 시각은 +09:00) */
function post(daysAgo, title, {contents = '', url} = {}) {
  const t = NOW_MS - daysAgo * DAY;
  const datetime = new Date(t + 9 * 60 * 60 * 1000).toISOString().replace('Z', '+09:00');
  postSeq++;
  return {title, contents, url: url || `https://blog.naver.com/u${postSeq}/${postSeq}`, datetime};
}

function blogPage(documents, {total = documents.length, isEnd = true} = {}) {
  return {meta: {total_count: total, pageable_count: total, is_end: isEnd}, documents};
}

const ctx = (extra = {}) => ({core: '카페어니언', words: ['성수'], nowMs: NOW_MS, page: 1, ...extra});

// ── 협찬 글 (lib/services/sponsored_posts.dart 테스트와 같은 예) ──

test('협찬: 협찬·체험단·제공 표시가 있으면 협찬 글', () => {
  assert.ok(hp.looksSponsored('업체로부터 제공받아 작성한 글입니다'));
  assert.ok(hp.looksSponsored('리엠피레 체험단으로 다녀왔어요'));
  assert.ok(hp.looksSponsored('[레뷰] 리엠피레 파스타'));
});

test("협찬: '광고 아님'·'협찬X'·'내돈내산'처럼 아니라고 밝힌 글은 협찬 글이 아니다", () => {
  assert.ok(!hp.looksSponsored('#광고아님 #내돈내산 리엠피레 후기'));
  assert.ok(!hp.looksSponsored('광고 아니고 직접 사 먹은 후기'));
  assert.ok(!hp.looksSponsored('협찬X 솔직후기'));
  assert.ok(!hp.looksSponsored('체험단 아니에요! 재방문'));
  assert.ok(!hp.looksSponsored('내 돈 내 산 리엠피레'));
  assert.ok(!hp.looksSponsored('광고 없는 솔직 후기'));
  assert.ok(!hp.looksSponsored('협찬❌ 찐후기'));
});

test("협찬: '내돈내산 아님'은 직접 사지 않았다는 뜻이라 협찬 글, 표시가 없으면 아니다", () => {
  assert.ok(hp.looksSponsored('내돈내산 아님, 소정의 원고료를 받았어요'));
  assert.ok(hp.looksSponsored('이번 글은 내돈내산X'));
  assert.ok(!hp.looksSponsored('리엠피레 파스타 맛있어요'));
});

// ── 이름 ──

test('이름: 괄호 빼고 붙여 쓰기, 지점 표시는 그대로, 구 꺼내기', () => {
  assert.strictEqual(hp.coreName('카페 어니언 (성수)'), '카페어니언');
  assert.strictEqual(hp.coreName('수(SOO)'), '수');
  assert.strictEqual(hp.coreName('프랑스루브르바게트 성수점'), '프랑스루브르바게트성수점');
  assert.strictEqual(hp.coreName('LOOOP 루프 베이커리·카페'), 'looop루프베이커리카페');
  assert.strictEqual(hp.squash(hp.htmlPlain('<b>LOOOP</b> 루프 &amp; 카페!')), 'looop루프카페');
  assert.strictEqual(hp.guOf('서울 성동구 성수동2가 316-55'), '성동구');
  assert.strictEqual(hp.categoryLeaf('음식점 > 카페 > 커피전문점'), '커피전문점');
});

test('글 세기: 제목·미리보기에 이름이 든 글만, 협찬 표시 글은 빼고, 84일보다 오래된 글은 안 센다', () => {
  const st = hp.newTally();
  const docs = [
    post(1, '<b>카페</b> <b>어니언</b> 성수 다녀옴'), // 태그를 지우면 이름이 붙는다
    post(2, '성수 카페 투어', {contents: '어니언 말고 다른 곳'}), // 이름이 붙어 있지 않다
    post(3, '카페 어니언 성수', {contents: '체험단으로 방문했어요'}), // 협찬
    post(4, '카페어니언 안국', {contents: '광고 아님 내돈내산'}), // '아님'이라 센다 (동네 낱말 없음)
    post(90, '카페 어니언 성수 옛날 글'),
  ];
  assert.strictEqual(hp.tallyPage(st, blogPage(docs), ctx()), 'stop');
  const s = hp.blogStats(st, NOW_MS);
  assert.strictEqual(s.recent, 2);
  assert.strictEqual(s.prior, 0);
  assert.strictEqual(s.sponsored, 1);
  assert.strictEqual(s.strictShare, 0.5);
  assert.deepStrictEqual(s.urls, [docs[0].url, docs[3].url]);
});

// ── 숫자 ──

test('숫자: 최근·이전, 주별 12주, 한 주 몰림, 동네 이름 비율, 끝까지 봄', () => {
  const st = hp.newTally();
  const name = (d, area = true) => post(d, area ? '카페 어니언 성수 후기' : '카페 어니언 후기');
  const docs = [name(1), name(2), name(3), name(10, false), name(20, false), name(30), name(40, false), name(50, false),
    name(60, false), name(100)];
  assert.strictEqual(hp.tallyPage(st, blogPage(docs), ctx()), 'stop');
  const s = hp.blogStats(st, NOW_MS);
  assert.strictEqual(s.recent, 5);
  assert.strictEqual(s.prior, 4);
  assert.deepStrictEqual(s.weekly, [0, 0, 0, 1, 1, 0, 1, 1, 0, 1, 1, 3]); // 오래된 주 → 이번 주
  assert.strictEqual(s.burst, 0.6); // 최근 5개 중 3개가 11/21~23
  assert.strictEqual(round2(s.strictShare), 0.44); // 9개 중 4개에 '성수'
  assert.ok(s.comparable);
  assert.ok(!s.isNew); // 100일 전 글이 있다
});

test('숫자: 검색을 끝까지 봤고 이름 든 가장 오래된 글이 8주(56일) 안이면 새로 생긴 곳', () => {
  const st = hp.newTally();
  hp.tallyPage(st, blogPage([post(2, '카페 어니언 성수'), post(50, '카페 어니언 오픈')]), ctx());
  const s = hp.blogStats(st, NOW_MS);
  assert.ok(s.comparable && s.isNew);

  // 첫 글이 60일 전이면 새로 생긴 곳이 아니다
  const old = hp.newTally();
  hp.tallyPage(old, blogPage([post(2, '카페 어니언 성수'), post(60, '카페 어니언 오픈')]), ctx());
  assert.ok(!hp.blogStats(old, NOW_MS).isNew);
});

test('고르기: 새로 생긴 가게도 줄고 있으면(최근 4주 < 그 전) 뜨는 곳이 아니다', () => {
  const base = {branches: 1, strictShare: 1, comparable: true, isNew: true};
  assert.strictEqual(hp.classify({...base, recent: 12, prior: 0}), 'rising');
  assert.strictEqual(hp.classify({...base, recent: 12, prior: 12}), 'rising');
  assert.strictEqual(hp.classify({...base, recent: 12, prior: 20}), 'steady');
});

test('숫자: 카카오가 볼 수 있는 한도에서 끊으면(is_end인데 total보다 적게 봄) 비교 불가', () => {
  const st = hp.newTally();
  const many = (n, d) => Array.from({length: n}, () => post(d, '카페 어니언 성수'));
  assert.strictEqual(hp.tallyPage(st, blogPage(many(50, 1), {total: 9000, isEnd: false}), ctx()), 'more');
  assert.strictEqual(hp.tallyPage(st, blogPage(many(50, 2), {total: 9000, isEnd: true}), ctx({page: 2})), 'stop');
  const s = hp.blogStats(st, NOW_MS);
  assert.strictEqual(s.recent, 100);
  assert.ok(!s.comparable && !s.isNew);
});

test('숫자: 84일 전까지 가면 그만 보고 비교할 수 있다, 25쪽에서 못 가면 비교 불가', () => {
  const st = hp.newTally();
  const docs = [post(5, '카페 어니언 성수'), post(85, '다른 글')];
  assert.strictEqual(hp.tallyPage(st, blogPage(docs, {total: 900, isEnd: false}), ctx()), 'stop');
  assert.ok(hp.blogStats(st, NOW_MS).comparable);

  const capped = hp.newTally();
  const recentDocs = [post(1, '카페 어니언 성수'), post(1, '카페 어니언 성수'), post(1, '카페 어니언 성수')];
  assert.strictEqual(hp.tallyPage(capped, blogPage(recentDocs, {total: 9000, isEnd: false}), ctx({page: 25})), 'stop');
  assert.ok(!hp.blogStats(capped, NOW_MS).comparable);
});

test('숫자: 4주 전까지 봤는데 이름 든 최근 글이 3개 미만이면 그만 (첫 쪽·뒤 쪽)', () => {
  const filler = (d) => post(d, '성수 맛집 모음');
  const few = hp.newTally();
  const docs = [post(1, '카페 어니언 성수'), post(3, '카페 어니언 성수'), filler(10), filler(35)];
  assert.strictEqual(hp.tallyPage(few, blogPage(docs, {total: 500, isEnd: false}), ctx()), 'stop');
  assert.ok(few.earlyExit);

  const enough = hp.newTally();
  const docs3 = [post(1, '카페 어니언 성수'), post(2, '카페 어니언 성수'), post(3, '카페 어니언 성수'), filler(35)];
  assert.strictEqual(hp.tallyPage(enough, blogPage(docs3, {total: 500, isEnd: false}), ctx()), 'more');

  // 검색이 느슨해 첫 쪽이 며칠 치뿐이어도, 뒤 쪽에서 4주 전에 닿을 때 같은 규칙으로 그만
  const loose = hp.newTally();
  assert.strictEqual(hp.tallyPage(loose, blogPage([post(1, '카페 어니언 성수'), filler(2)], {total: 5000, isEnd: false}), ctx()), 'more');
  assert.strictEqual(hp.tallyPage(loose, blogPage([filler(15)], {total: 5000, isEnd: false}), ctx({page: 2})), 'more');
  assert.strictEqual(hp.tallyPage(loose, blogPage([filler(30)], {total: 5000, isEnd: false}), ctx({page: 3})), 'stop');
  assert.ok(loose.earlyExit && !hp.blogStats(loose, NOW_MS).comparable);
});

test('숫자: 쪽 사이에 같은 글이 또 나오면 한 번만 센다', () => {
  const st = hp.newTally();
  const p = post(1, '카페 어니언 성수');
  hp.tallyPage(st, blogPage([p, post(2, '카페 어니언 성수')], {total: 100, isEnd: false}), ctx());
  hp.tallyPage(st, blogPage([p, post(90, 'x')], {total: 100, isEnd: false}), ctx({page: 2}));
  assert.strictEqual(hp.blogStats(st, NOW_MS).recent, 2);
});

// ── 뜨는 곳 고르기 ──

test('고르기: 배수·점수, 체인 → 다른 뜻 → 비교 불가 → 뜨는/꾸준 순서', () => {
  assert.strictEqual(hp.rawRatio(12, 8), 3);
  assert.strictEqual(hp.rawRatio(12, 0), null);
  assert.strictEqual(hp.riseScore(20, 8), 60); // (23/7)배 → 3배까지만
  assert.strictEqual(round2(hp.riseScore(12, 30)), 10); // 12 × 15/18
  const base = {branches: 1, strictShare: 0.8, comparable: true, recent: 20, prior: 8, isNew: false};
  assert.strictEqual(hp.classify(base), 'rising');
  assert.strictEqual(hp.classify({...base, branches: 30, strictShare: 0.1}), 'chain');
  assert.strictEqual(hp.classify({...base, strictShare: 0.29, comparable: false}), 'ambiguous');
  assert.strictEqual(hp.classify({...base, comparable: false}), 'incomparable');
  assert.strictEqual(hp.classify({...base, recent: 12, prior: 20}), 'steady'); // 1.2배
  assert.strictEqual(hp.classify({...base, recent: 13, prior: 20}), 'rising'); // 1.3배
  assert.strictEqual(hp.classify({...base, prior: 0}), 'steady'); // 평소 글이 없고 새로 생긴 곳도 아님
  assert.strictEqual(hp.classify({...base, prior: 0, isNew: true}), 'rising');
});

// ── 체인 ──

test('체인: 지점 표시·동네 낱말을 뗀 브랜드 이름', () => {
  const w = ['성수'];
  assert.strictEqual(hp.brandOf('스타벅스 성수역점', w), '스타벅스');
  assert.strictEqual(hp.brandOf('RSG 성수', w), 'RSG');
  assert.strictEqual(hp.brandOf('소문난성수감자탕 별관', w), '소문난성수감자탕'); // 파일럿에선 '별관'이 브랜드가 됐다
  assert.strictEqual(hp.brandOf('자연도소금빵 in성수', w), '자연도소금빵');
  assert.strictEqual(hp.brandOf('브릭샌드 성수팩토리', w), '브릭샌드');
  assert.strictEqual(hp.brandOf('뮬 연남', ['연남']), '뮬 연남'); // 한 글자만 남으면 그대로
  assert.strictEqual(hp.brandOf('리치몬드과자점 성산본점', ['연남']), '리치몬드과자점');
  assert.strictEqual(hp.brandOf('을밀대 본점', ['연남']), '을밀대');
  assert.strictEqual(hp.brandOf('성수족발', w), '성수족발'); // 낱말 하나면 동네 이름을 떼지 않는다
  assert.strictEqual(hp.brandOf('성수 감자탕', w), '성수 감자탕'); // 업종 이름만 남으면 그대로
  assert.ok(hp.isAreaToken('성수동2가', w) && hp.isAreaToken('in성수', w) && !hp.isAreaToken('소문난성수감자탕', w));
});

test('체인: 카카오 분류 끝 단계가 이름 앞에 있으면 그것도 찾되 업종 이름은 찾지 않는다', () => {
  const w = ['성수'];
  assert.deepStrictEqual(
    hp.brandQueries({name: '버거킹 플레임그라운드 성수점', category: '버거킹'}, w),
    ['버거킹 플레임그라운드', '버거킹'],
  );
  assert.deepStrictEqual(hp.brandQueries({name: '칼국수집 성수', category: '칼국수'}, w), ['칼국수집']);
  assert.deepStrictEqual(hp.brandQueries({name: '스타벅스 성수역점', category: '스타벅스'}, w), ['스타벅스']);
});

test('체인: 전국 매장 수 = total_count × 첫 쪽 중 이름이 브랜드로 시작하는 비율', () => {
  const docs = (names) => names.map((place_name) => ({place_name}));
  assert.strictEqual(hp.branchCount('스타벅스', {total_count: 1800}, docs(Array(15).fill('스타벅스 어디점'))), 1800);
  const mixed = docs(['다운타우너 한남', '다운타우너 잠실', '다운 타우너 안국', '타우너 식당', '다른가게']);
  assert.strictEqual(hp.branchCount('다운타우너', {total_count: 40}, mixed), 24);
  assert.strictEqual(hp.branchCount('없는가게', {total_count: 0}, []), 0);
});

// ── 구글 ──

const offset = (place, northM, eastM) => ({
  latitude: place.lat + northM / 110574,
  longitude: place.lng + eastM / (111320 * Math.cos((place.lat * Math.PI) / 180)),
});

test('구글: 100m 안 + 이름 비슷, 또는 300m 안 + 이름 같음', () => {
  const place = {name: '따우전드 성수점', lat: 37.5446, lng: 127.0503};
  const far = {id: 'far', displayName: {text: '따우전드'}, location: offset(place, 0, 500)};
  const near = {id: 'near', displayName: {text: '따우전드 성수'}, location: offset(place, 40, 0)};
  assert.strictEqual(hp.googleMatch(place, [far, near]).id, 'near');
  const sameName250 = {id: 's', displayName: {text: '따우전드 서울숲점'}, location: offset(place, 250, 0)};
  assert.strictEqual(hp.googleMatch(place, [sameName250]).id, 's'); // 지점 표시를 떼면 같은 이름
  const similar250 = {id: 'x', displayName: {text: '따우전드 커피'}, location: offset(place, 250, 0)};
  assert.strictEqual(hp.googleMatch(place, [similar250]), null);
  const other = {id: 'o', displayName: {text: '블루보틀'}, location: offset(place, 10, 0)};
  assert.strictEqual(hp.googleMatch(place, [other]), null);
  assert.ok(hp.similarName('카페 어니언', '카페 어니온')); // 두 글자 묶음 3/5 같음
  assert.ok(!hp.similarName('카페 어니언 성수', 'Cafe Onion')); // 영어 이름은 못 맞춘다 → 사람 확인
});

test('구글: 자동 통과 = 리뷰 30개 이상 + 최근 4주 글 < 리뷰 수', () => {
  assert.ok(hp.autoPass({found: true, reviews: 30}, 29));
  assert.ok(!hp.autoPass({found: true, reviews: 30}, 30));
  assert.ok(!hp.autoPass({found: true, reviews: 29}, 5));
  assert.ok(!hp.autoPass({found: false}, 1));
  assert.ok(!hp.autoPass(null, 1));
});

test('구글: 폐업 상태를 알려 주고, 평점·리뷰 수는 판단에만 쓴다', async () => {
  const place = {name: '폐업카페', lat: 37.544, lng: 127.056};
  const fetchFn = fakeFetch(() => ({
    body: {
      places: [{id: 'g1', displayName: {text: '폐업카페'}, location: offset(place, 5, 5), rating: 4.4, userRatingCount: 80,
        businessStatus: 'CLOSED_PERMANENTLY'}],
    },
  }));
  const client = hp.makeClient({kakaoKey: 'k', googleKey: 'gkey', fetchFn, delayMs: 0, sleep: noSleep});
  const g = await hp.googleCheck(client, place);
  assert.deepStrictEqual(g, {checked: true, found: true, id: 'g1', reviews: 80, closed: true});
  const call = fetchFn.calls[0];
  assert.strictEqual(call.init.method, 'POST');
  assert.strictEqual(call.init.headers['X-Goog-Api-Key'], 'gkey');
  assert.strictEqual(call.init.headers['X-Goog-FieldMask'], hp.GOOGLE_FIELDS);
  const body = JSON.parse(call.init.body);
  assert.strictEqual(body.textQuery, '폐업카페');
  assert.strictEqual(body.locationBias.circle.radius, 300);
});

// ── 사람 확인 ──

test('사람 확인: 자동 통과·이유들·11~20위·팀원이 정한 것·신고', () => {
  const ok = {checked: true, google: {found: true, reviews: 100}, recent: 20, burst: 0.3, sponsoredShare: 0.1, isNew: false};
  assert.deepStrictEqual(hp.decideReview(ok), {review: 'auto', reasons: []});
  assert.deepStrictEqual(hp.decideReview({...ok, google: {found: true, reviews: 15}}).reasons, ['구글 리뷰가 적어요']);
  assert.deepStrictEqual(hp.decideReview({...ok, google: {found: false}, isNew: true}), {
    review: 'pending',
    reasons: ['구글에 없어요', '새로 생긴 곳'],
  });
  assert.deepStrictEqual(hp.decideReview({...ok, burst: 0.6, sponsoredShare: 0.3}).reasons, ['한 주에 몰렸어요', '협찬 문구가 많아요']);
  assert.deepStrictEqual(hp.decideReview({...ok, sponsoredShare: null}).reasons, ['협찬 확인 전']);
  assert.deepStrictEqual(hp.decideReview({...ok, checked: false, google: null, sponsoredShare: undefined}), {
    review: 'pending',
    reasons: ['구글 확인 전'],
  });
  assert.deepStrictEqual(hp.decideReview({...ok, reportCount: 2}), {review: 'pending', reasons: ['신고 2건']});
  // 팀원이 정한 것은 그대로 (이유는 다시 적는다)
  assert.deepStrictEqual(hp.decideReview({...ok, burst: 0.9, decision: 'approved'}), {
    review: 'approved',
    reasons: ['한 주에 몰렸어요'],
  });
  assert.strictEqual(hp.decideReview({...ok, decision: 'rejected'}).review, 'rejected');
  assert.strictEqual(hp.decideReview({...ok, decision: 'pending'}).review, 'auto');
  const prev = {rising: [{kakaoId: '1', review: 'approved'}, {kakaoId: 2, review: 'rejected'}, {kakaoId: '3', review: 'pending'}]};
  assert.deepStrictEqual([...hp.decisionsOf(prev)], [['1', 'approved'], ['2', 'rejected']]);
});

test('신고: 30일 안, 한 사람은 한 건, 다른 동네는 안 센다', () => {
  const at = (d) => new Date(NOW_MS - d * DAY);
  const reports = [
    {areaCode: 'A1', kakaoId: '10', uid: 'u1', createdAt: at(1)},
    {areaCode: 'A1', kakaoId: '10', uid: 'u1', createdAt: at(2)}, // 같은 사람
    {areaCode: 'A1', kakaoId: '10', uid: 'u2', createdAt: {toMillis: () => NOW_MS - 29 * DAY}}, // Timestamp 모양
    {areaCode: 'A1', kakaoId: '10', uid: 'u3', createdAt: at(31)}, // 30일 지남
    {areaCode: 'B2', kakaoId: '10', uid: 'u4', createdAt: at(1)}, // 다른 동네
    {areaCode: 'A1', kakaoId: 11, uid: 'u5', createdAt: null}, // 시각이 아직 없으면 막 들어온 것
  ];
  const counts = hp.reportCounts(reports, {areaCode: 'A1', nowMs: NOW_MS});
  assert.strictEqual(counts.get('10'), 2);
  assert.strictEqual(counts.get('11'), 1);
});

test('신고: 2건이 되면 확인 대기로 돌리고, 거절된 곳·이미 돌린 곳은 그대로', () => {
  const rising = [
    {kakaoId: '1', review: 'approved', reasons: []},
    {kakaoId: '2', review: 'rejected', reasons: []},
    {kakaoId: '3', review: 'pending', reasons: ['신고 2건']},
  ];
  const next = hp.holdReported(rising, '1');
  assert.deepStrictEqual(next[0], {kakaoId: '1', review: 'pending', reasons: ['신고 2건']});
  assert.strictEqual(next[1], rising[1]);
  assert.strictEqual(hp.holdReported(rising, '2'), null);
  assert.strictEqual(hp.holdReported(rising, '3'), null);
  assert.strictEqual(hp.holdReported(rising, '999'), null);
});

// ── T맵 ──

const kakaoPlace = (id, name, extra = {}) => ({
  id, name, category: '', code: 'FD6', group: '음식점', address: '서울 성동구 성수동2가 1', roadAddress: '', phone: '',
  placeUrl: `https://place.map.kakao.com/${id}`, lat: 37.544, lng: 127.056, ...extra,
});

test('T맵: 지점·동네 낱말을 뗀 이름으로 찾고, 다른 지점·다른 족발집은 맞추지 않는다', () => {
  const w = ['성수'];
  const places = [
    kakaoPlace('1', '한정선 성수본점'),
    kakaoPlace('2', 'RSG'),
    kakaoPlace('3', '소문난성수감자탕 별관'),
    kakaoPlace('4', '소문난성수감자탕'),
    kakaoPlace('5', '앤더슨씨 성수'),
    kakaoPlace('6', '권식족발'),
    kakaoPlace('7', '광장족발 본가'),
    kakaoPlace('8', '성수 족발'),
    kakaoPlace('9', '대도식당 성수점'),
  ];
  const id = (name) => (hp.matchTmap(name, places, w) || {id: null}).id;
  assert.strictEqual(id('RSG 성수'), '2');
  assert.strictEqual(id('한정선 성수본점'), '1');
  assert.strictEqual(id('소문난성수감자탕 본관'), '4'); // 별관이 아니라 본관
  assert.strictEqual(id('앤더슨씨 성수점'), '5');
  assert.strictEqual(id('성수족발'), null); // 예전에 다른 족발집과 맞았던 경우
  assert.strictEqual(id('대도식당 왕십리본점'), null); // 다른 지점
  assert.strictEqual(id('코끼리베이글 성수점'), null);
  assert.strictEqual(hp.matchTmap('성수족발', [...places, kakaoPlace('10', '성수족발')], w).id, '10');
});

test('T맵: 이 동네 구의 순위에서 현지인·외지인 순위를 합친다', () => {
  const area = {gu: '성동구', words: ['성수']};
  const places = [kakaoPlace('1', '한정선 성수본점'), kakaoPlace('2', 'RSG'), kakaoPlace('5', '앤더슨씨 성수')];
  const tmap = {gu: {성동구: {local: ['RSG 성수', '한정선 성수본점', '없는가게'], visitor: ['한정선 성수본점', 'RSG 성수', '앤더슨씨 성수점']}}};
  const got = hp.tmapMatches(area, places, tmap).map((m) => [m.place.id, m.localRank, m.visitorRank]);
  assert.deepStrictEqual(got, [['2', 1, 2], ['1', 2, 1], ['5', null, 3]]);
  assert.deepStrictEqual(hp.tmapMatches({gu: '마포구', words: []}, places, tmap), []);
  const popular = got.map(([kakaoId, localRank, visitorRank]) => ({kakaoId, localRank, visitorRank}));
  assert.deepStrictEqual(popular.reverse().sort(hp.byRank).map((p) => p.kakaoId), ['2', '1', '5']);
});

// ── 영역 ──

// 성수 근처 약 210m × 200m 네모 (좌표는 [경도, 위도])
const SQUARE = [[[127.0548, 37.5431], [127.0572, 37.5431], [127.0572, 37.5449], [127.0548, 37.5449], [127.0548, 37.5431]]];
const north = (m) => 37.5449 + m / 110574;

test('영역: 안, 경계 밖 100m까지, 그보다 멀면 밖', () => {
  assert.ok(hp.insideArea(SQUARE, 37.544, 127.056));
  assert.ok(hp.withinArea(SQUARE, 37.544, 127.056));
  assert.ok(!hp.insideArea(SQUARE, north(50), 127.056));
  assert.ok(Math.abs(hp.edgeMeters(SQUARE, north(50), 127.056) - 50) < 1);
  assert.ok(hp.withinArea(SQUARE, north(50), 127.056));
  assert.ok(hp.withinArea(SQUARE, north(99), 127.056));
  assert.ok(!hp.withinArea(SQUARE, north(150), 127.056));
  assert.ok(!hp.withinArea(SQUARE, NaN, 127.056));
  // 사각형은 경계 밖 100m까지 넓힌다
  const [w, s, e, n] = hp.areaRect(SQUARE);
  assert.ok(Math.abs((37.5431 - s) * 110574 - 100) < 1 && Math.abs((n - 37.5449) * 110574 - 100) < 1);
  assert.ok(w < 127.0548 && e > 127.0572);
});

test('동네 차례: 한 번도 안 센 동네 → 오래전에 센 동네, 실패한 동네는 시도한 때로', () => {
  const areas = ['A', 'B', 'C', 'D'].map((code) => ({code, name: code, short: code, gu: 'g', center: {lat: 1, lng: 2}}));
  const meta = [
    {code: 'A', updatedAt: new Date(NOW_MS - 1 * DAY), triedAt: new Date(NOW_MS - 1 * DAY)},
    {code: 'B', updatedAt: {toMillis: () => NOW_MS - 5 * DAY}, triedAt: null},
    {code: 'C', updatedAt: null, triedAt: new Date(NOW_MS - 2 * DAY)}, // 한 번 실패
  ];
  assert.deepStrictEqual(hp.areaOrder(areas, meta).map((a) => a.code), ['D', 'B', 'C', 'A']);
  const t = new Date(NOW_MS);
  const after = hp.metaAreasAfter(areas, meta, 'D', {updatedAt: t, triedAt: t});
  assert.deepStrictEqual(after[3], {code: 'D', name: 'D', short: 'D', gu: 'g', center: {lat: 1, lng: 2}, updatedAt: t, triedAt: t});
  assert.strictEqual(after[0].updatedAt, meta[0].updatedAt);
  assert.strictEqual(after[2].updatedAt, null);
});

// ── 가져오기 ──

function noSleep() {
  return Promise.resolve();
}

/** fetch 대신: handler(url, init)가 {status, body}를 돌려준다 */
function fakeFetch(handler) {
  const calls = [];
  const fn = async (url, init = {}) => {
    calls.push({url, init});
    const {status = 200, body = {}} = (await handler(url, init, calls.length)) || {};
    const text = typeof body === 'string' ? body : JSON.stringify(body);
    return {ok: status < 400, status, text: async () => text};
  };
  fn.calls = calls;
  return fn;
}

test('가져오기: 429면 기다렸다 다시 하고, 동시에 5개까지만 보낸다', async () => {
  let active = 0;
  let most = 0;
  const waits = [];
  const fetchFn = fakeFetch(async (url, init, n) => {
    active++;
    most = Math.max(most, active);
    await new Promise((resolve) => setTimeout(resolve, 2));
    active--;
    return n === 1 ? {status: 429, body: {}} : {body: {meta: {total_count: 0, is_end: true}, documents: []}};
  });
  const client = hp.makeClient({kakaoKey: 'kkey', fetchFn, delayMs: 0, sleep: async (ms) => waits.push(ms)});
  await Promise.all(Array.from({length: 20}, (_, i) => client.kakao('https://dapi.kakao.com/v2/search/blog', {query: `q${i}`})));
  assert.strictEqual(fetchFn.calls.length, 21);
  assert.deepStrictEqual(waits, [2000]);
  assert.ok(most <= 5, `동시에 ${most}개`);
  assert.strictEqual(fetchFn.calls[0].init.headers.Authorization, 'KakaoAK kkey');
  assert.ok(fetchFn.calls.every((c) => !c.url.includes('kkey')));
});

test('가져오기: 카카오 키가 거절되면(401) 멈추고 더 보내지 않는다, 오류 글에 키는 없다', async () => {
  const fetchFn = fakeFetch(() => ({status: 401, body: {errorType: 'AccessDeniedError', message: 'cannot find appKey'}}));
  const client = hp.makeClient({kakaoKey: 'secret-kakao', fetchFn, delayMs: 0, sleep: noSleep});
  await assert.rejects(client.kakao('https://dapi.kakao.com/v2/search/blog', {query: 'a'}), (e) => {
    return e.fatal === true && /키가 거절/.test(e.message) && !e.message.includes('secret-kakao');
  });
  await assert.rejects(client.kakao('https://dapi.kakao.com/v2/search/blog', {query: 'b'}), (e) => e.fatal === true);
  assert.strictEqual(fetchFn.calls.length, 1);
});

test('가져오기: 구글 키가 거절되면(403) 구글만 멈추고 남은 곳은 확인 전으로', async () => {
  const fetchFn = fakeFetch(() => ({status: 403, body: {error: {status: 'PERMISSION_DENIED'}}}));
  const client = hp.makeClient({kakaoKey: 'k', googleKey: 'g', fetchFn, delayMs: 0, sleep: noSleep});
  assert.deepStrictEqual(await hp.googleCheck(client, {name: 'a', lat: 37.5, lng: 127}), {checked: false, found: false});
  assert.deepStrictEqual(await hp.googleCheck(client, {name: 'b', lat: 37.5, lng: 127}), {checked: false, found: false});
  assert.strictEqual(fetchFn.calls.length, 1);
  assert.ok(!client.hasGoogle() && /구글 키가 거절/.test(client.googleStopped()));
});

/** 카카오 분류 검색 대신: rect 안의 장소를 15개씩 */
function categoryHandler(places) {
  return (url) => {
    const q = new URL(url).searchParams;
    const [w, s, e, n] = q.get('rect').split(',').map(Number);
    const code = q.get('category_group_code');
    const inRect = places.filter((p) => p.code === code && p.lng >= w && p.lng <= e && p.lat >= s && p.lat <= n);
    const page = Number(q.get('page'));
    const docs = inRect.slice((page - 1) * 15, page * 15);
    return {
      body: {
        meta: {total_count: inRect.length, pageable_count: Math.min(45, inRect.length), is_end: page * 15 >= Math.min(45, inRect.length)},
        documents: docs.map((p) => ({
          id: p.id, place_name: p.name, category_name: p.category || '음식점 > 한식', category_group_code: p.code,
          address_name: '서울 성동구 성수동2가 1-1', road_address_name: '서울 성동구 아차산로 1', phone: '02-000-0000',
          place_url: `http://place.map.kakao.com/${p.id}`, x: String(p.lng), y: String(p.lat),
        })),
      },
    };
  };
}

test('장소 모으기: 한 칸에 45곳이 넘으면 4칸으로 나누고, 영역 밖 100m보다 먼 곳은 뺀다', async () => {
  const places = [];
  for (let i = 0; i < 60; i++) {
    places.push({id: `p${String(i).padStart(2, '0')}`, name: `가게${i}`, code: 'CE7',
      lat: 37.5432 + (i % 10) * 0.00016, lng: 127.0549 + Math.floor(i / 10) * 0.0004});
  }
  places.push({id: 'edge', name: '경계밖50m', code: 'CE7', lat: north(50), lng: 127.056});
  places.push({id: 'corner', name: '모서리밖', code: 'CE7', lat: north(90), lng: 127.0572 + 90 / 88268}); // 대각선 127m
  const fetchFn = fakeFetch(categoryHandler(places));
  const client = hp.makeClient({kakaoKey: 'k', fetchFn, delayMs: 0, sleep: noSleep});
  const got = await hp.fetchAreaPlaces(client, {polygons: SQUARE});
  assert.strictEqual(got.length, 61);
  assert.ok(got.some((p) => p.id === 'edge') && !got.some((p) => p.id === 'corner'));
  const rects = fetchFn.calls.map((c) => new URL(c.url).searchParams.get('rect'));
  assert.ok(new Set(rects).size > 2, '나눠서 다시 찾는다');
  const first = got.find((p) => p.id === 'p00');
  assert.deepStrictEqual(first, {
    id: 'p00', name: '가게0', category: '한식', code: 'CE7', group: '카페', address: '서울 성동구 성수동2가 1-1',
    roadAddress: '서울 성동구 아차산로 1', phone: '02-000-0000', placeUrl: 'https://place.map.kakao.com/p00',
    lat: 37.5432, lng: 127.0549,
  });
});

// ── 동네 하나 끝까지 (가짜 카카오·구글) ──

test('동네 하나: 모으기 → 글 세기 → 거르기 → 구글 확인 → 사람 확인 → T맵', async () => {
  const area = {
    code: 'T001', name: '테스트거리', short: '테스트', gu: '성동구', words: ['성수'],
    center: {lat: 37.544, lng: 127.056}, polygons: SQUARE,
  };
  const at = (northM, eastM) => ({lat: 37.544 + northM / 110574, lng: 127.056 + eastM / 88268});
  const places = [
    {id: 'A', name: '카페 뜨는집', code: 'CE7', category: '음식점 > 카페', ...at(0, 0)},
    {id: 'B', name: '스타벅스 성수역점', code: 'CE7', category: '음식점 > 카페 > 커피전문점 > 스타벅스', ...at(20, 20)},
    {id: 'C', name: '각별한', code: 'FD6', ...at(-20, 20)},
    {id: 'D', name: '조용한집', code: 'FD6', ...at(30, -30)},
    {id: 'E', name: '폐업카페', code: 'CE7', ...at(-30, -30)},
    {id: 'F', name: '새가게', code: 'FD6', ...at(40, 10)},
    {id: 'G', name: '성수족발', code: 'FD6', lat: north(50), lng: 127.056}, // 경계 밖 50m
    {id: 'H', name: '멀리가게', code: 'FD6', lat: north(90), lng: 127.0572 + 90 / 88268}, // 모서리 밖 127m
    {id: 'I', name: '권식족발', code: 'FD6', ...at(-40, 40)},
    {id: 'J', name: '몰린집', code: 'FD6', ...at(10, -50)},
    {id: 'K', name: '느슨한집', code: 'FD6', ...at(-10, 50)},
    {id: 'L', name: '인기카페', code: 'CE7', ...at(50, 50)},
  ];
  const named = (name, n, from, step, extra = '성수') => Array.from({length: n}, (_, i) => post(from + i * step, `${name} ${extra} 후기`));
  const aPosts = [
    ...named('카페 뜨는집', 20, 0.5, 1.35),
    post(2, '카페 뜨는집 성수', {contents: '체험단으로 방문했어요'}),
    post(3, '카페 뜨는집 성수', {contents: '레뷰 체험단'}),
    ...named('카페 뜨는집', 8, 30, 6),
    post(100, '카페 뜨는집 성수 오픈'),
  ];
  const blog = {
    '카페 뜨는집 성동구': {docs: aPosts},
    '스타벅스 성수역점 성동구': {docs: [...named('스타벅스 성수역점', 30, 0.5, 0.9), ...named('스타벅스 성수역점', 10, 30, 5), post(90, 'x')]},
    '각별한 성동구': {docs: [...named('각별한', 2, 1, 1), ...named('각별한', 13, 3, 1.5, '하루'), ...named('각별한', 5, 40, 5, '하루'), post(90, 'x')]},
    // 84일보다 오래된 글이 있어야 새로 생긴 곳이 아니다 (없으면 81일 전 첫 글 = 새로 생긴 곳이 된다)
    '조용한집 성동구': {docs: [...named('조용한집', 12, 1, 2), ...named('조용한집', 30, 29, 1.8), post(100, '조용한집 성수 오픈')]},
    '폐업카페 성동구': {docs: [...named('폐업카페', 15, 1, 1.5), ...named('폐업카페', 2, 40, 10), post(100, '폐업카페 성수 오픈')]},
    '새가게 성동구': {docs: named('새가게', 11, 1, 2.2)},
    '성수족발 성동구': {docs: [...named('성수족발', 5, 1, 3), post(40, 'x')]},
    '권식족발 성동구': {docs: [...named('권식족발', 3, 1, 3), post(40, 'x')]},
    '몰린집 성동구': {docs: [...named('몰린집', 12, 0.2, 0.13), ...named('몰린집', 4, 40, 5), post(100, '몰린집 성수 오픈')]},
    '느슨한집 성동구': {docs: named('느슨한집', 100, 0.01, 0.005), total: 9000, endAfterPage: 2},
    '인기카페 성동구': {docs: [...named('인기카페', 14, 1, 1.8), ...named('인기카페', 6, 30, 8), post(100, '인기카페 성수 오픈')]},
    '카페 뜨는집 성동구 제공받아': {docs: [aPosts[5]]},
  };
  const keyword = {
    스타벅스: {total: 1800, names: Array(15).fill('스타벅스 어디점')},
  };
  const googleById = {
    '카페 뜨는집': [{id: 'gA', displayName: {text: '카페 뜨는집'}, location: {latitude: 37.5441, longitude: 127.0561}, rating: 4.6,
      userRatingCount: 150, businessStatus: 'OPERATIONAL'}],
    폐업카페: [{id: 'gE', displayName: {text: '폐업카페'}, location: {latitude: at(-30, -30).lat, longitude: at(-30, -30).lng},
      userRatingCount: 90, businessStatus: 'CLOSED_PERMANENTLY'}],
    몰린집: [{id: 'gJ', displayName: {text: '몰린집'}, location: {latitude: at(10, -50).lat, longitude: at(10, -50).lng},
      userRatingCount: 200, businessStatus: 'OPERATIONAL'}],
    인기카페: [{id: 'gL', displayName: {text: '인기카페'}, location: {latitude: at(50, 50).lat, longitude: at(50, 50).lng},
      userRatingCount: 300, businessStatus: 'OPERATIONAL'}],
  };
  const category = categoryHandler(places);
  const fetchFn = fakeFetch((url, init) => {
    if (url.startsWith('https://places.googleapis.com/')) {
      return {body: {places: googleById[JSON.parse(init.body).textQuery] || []}};
    }
    const u = new URL(url);
    const q = u.searchParams;
    if (u.pathname.endsWith('/category.json')) return category(url);
    if (u.pathname.endsWith('/keyword.json')) {
      const k = keyword[q.get('query')] || {total: 1, names: [q.get('query')]};
      return {body: {meta: {total_count: k.total, is_end: true}, documents: k.names.map((place_name) => ({place_name}))}};
    }
    // 블로그: 최신순 50개씩
    const b = blog[q.get('query')] || {docs: []};
    const docs = [...b.docs].sort((x, y) => Date.parse(y.datetime) - Date.parse(x.datetime));
    const page = Number(q.get('page'));
    const slice = docs.slice((page - 1) * 50, page * 50);
    const isEnd = b.endAfterPage ? page >= b.endAfterPage : page * 50 >= docs.length;
    return {body: {meta: {total_count: b.total || docs.length, pageable_count: docs.length, is_end: isEnd}, documents: slice}};
  });

  const tmap = {source: 'T맵 테스트', month: '2026-10', gu: {성동구: {local: ['스타벅스 성수역점', '성수족발'], visitor: ['성수족발']}}};
  const previous = {rising: [{kakaoId: 'J', review: 'approved'}, {kakaoId: 'X', review: 'rejected'}]};
  const reports = [
    {areaCode: 'T001', kakaoId: 'L', uid: 'u1', createdAt: new Date(NOW_MS - 2 * DAY)},
    {areaCode: 'T001', kakaoId: 'L', uid: 'u2', createdAt: new Date(NOW_MS - 10 * DAY)},
    {areaCode: 'T001', kakaoId: 'A', uid: 'u9', createdAt: new Date(NOW_MS - 1 * DAY)},
    {areaCode: 'T001', kakaoId: 'A', uid: 'u9', createdAt: new Date(NOW_MS - 1 * DAY)}, // 같은 사람 두 번
  ];
  const warnings = [];
  const usage = {};
  const doc = await hp.collectArea(area, {
    kakaoKey: 'test-kakao', googleKey: 'test-google', tmap, previous, reports, now: NOW, fetchFn, warnings, usage,
    delayMs: 0, sleep: noSleep,
  });

  assert.strictEqual(doc.code, 'T001');
  assert.strictEqual(doc.baseDate, '2026-11-24');
  assert.strictEqual(doc.scanned, 11); // H는 모서리 밖 127m
  assert.strictEqual(doc.candidates, 9);
  assert.deepStrictEqual(doc.funnel, {chain: 1, ambiguous: 1, incomparable: 1, burst: 1, rising: 5, steady: 1});
  assert.deepStrictEqual(doc.rising.map((p) => p.kakaoId), ['A', 'L', 'J', 'F']); // E는 구글에 폐업

  const [a, l, j, f] = doc.rising;
  assert.deepStrictEqual(a, {
    kakaoId: 'A', name: '카페 뜨는집', category: '카페', group: '카페', address: '서울 성동구 성수동2가 1-1',
    roadAddress: '서울 성동구 아차산로 1', phone: '02-000-0000', placeUrl: 'https://place.map.kakao.com/A',
    lat: places[0].lat, lng: places[0].lng, recent: 20, prior: 8, ratio: 5, isNew: false,
    weekly: a.weekly, burst: a.burst, strictShare: 1, sponsoredShare: 0.04, branches: 1, googlePlaceId: 'gA',
    review: 'auto', reasons: [],
  });
  assert.strictEqual(a.weekly.length, 12);
  assert.strictEqual(a.weekly.reduce((x, y) => x + y, 0), 28);
  assert.strictEqual(a.weekly[11], 5);
  assert.ok(a.burst < 0.6);
  assert.deepStrictEqual([l.review, l.reasons], ['pending', ['신고 2건']]);
  assert.deepStrictEqual([j.review, j.reasons, j.burst], ['approved', ['한 주에 몰렸어요'], 1]);
  assert.deepStrictEqual([f.review, f.reasons, f.isNew, f.ratio, f.googlePlaceId], ['pending', ['구글에 없어요', '새로 생긴 곳'], true, null, null]);
  assert.deepStrictEqual(doc.rising.filter((p) => p.isNew).map((p) => p.kakaoId), ['F']);
  assert.deepStrictEqual(doc.rising.map((p) => p.ratio), [5, 4.7, 6, null]);

  assert.deepStrictEqual(doc.popular, [{
    name: '성수족발', kakaoId: 'G', category: '한식', address: '서울 성동구 성수동2가 1-1', roadAddress: '서울 성동구 아차산로 1',
    placeUrl: 'https://place.map.kakao.com/G', lat: places[6].lat, lng: places[6].lng, localRank: 2, visitorRank: 1,
  }]);
  assert.strictEqual(doc.popularMonth, '2026-10');
  assert.strictEqual(doc.popularSource, 'T맵 테스트');

  // 구글 평점·리뷰 수는 저장하지 않는다
  const text = JSON.stringify(doc);
  assert.ok(!text.includes('rating') && !text.includes('userRatingCount') && !text.includes('"reviews"'));
  assert.deepStrictEqual(warnings, []);
  assert.strictEqual(usage.google, 5); // 뜨는 곳 5곳 모두 위 10곳 안 (폐업 포함)
  assert.ok(!fetchFn.calls.some((c) => c.url.includes(encodeURIComponent('멀리가게'))));
  assert.ok(fetchFn.calls.filter((c) => c.url.startsWith('https://dapi')).every((c) => c.init.headers.Authorization === 'KakaoAK test-kakao'));
});

test('동네 하나: 카카오 키가 거절되면 문서를 만들지 않고 멈춘다', async () => {
  const area = {code: 'T001', name: 't', short: 't', gu: '성동구', words: ['성수'], center: {lat: 37.544, lng: 127.056}, polygons: SQUARE};
  const fetchFn = fakeFetch(() => ({status: 401, body: {}}));
  await assert.rejects(
    hp.collectArea(area, {kakaoKey: 'bad-key', googleKey: 'g', now: NOW, fetchFn, delayMs: 0, sleep: noSleep}),
    (e) => e.fatal === true && /카카오 키가 거절/.test(e.message) && !e.message.includes('bad-key'),
  );
  await assert.rejects(hp.collectArea(area, {kakaoKey: '', now: NOW, fetchFn}), /카카오 키가 없어요/);
});

test('동네 목록 파일: 10곳, 영역은 닫힌 고리, 가운데 점은 영역 안', () => {
  const {areas} = require('./hot_areas.json');
  assert.strictEqual(areas.length, 10);
  for (const a of areas) {
    assert.ok(a.code && a.name && a.short && a.gu && a.words.length, a.name);
    for (const ring of a.polygons) assert.deepStrictEqual(ring[0], ring[ring.length - 1]);
    assert.ok(hp.insideArea(a.polygons, a.center.lat, a.center.lng), `${a.name} 가운데 점`);
  }
  const tmap = require('./hot_places_tmap.json');
  assert.match(tmap.month, /^\d{4}-\d{2}$/);
  for (const lists of Object.values(tmap.gu)) assert.ok(lists.local.length <= 10 && lists.visitor.length <= 10);
});

function round2(x) {
  return Math.round(x * 100) / 100;
}
