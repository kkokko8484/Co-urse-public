/**
 * 홈 '요즘 뜨는 곳' 모으기 (docs/specs/home_hot_places.md)
 * 매일 새벽 서버 함수(index.js hotPlacesDaily)가 동네(hot_areas.json) 1~2곳씩 돌아가며 다시 세서
 * Firestore hot_places/{동네 코드}에 저장한다. 앱은 동네 문서만 읽는다.
 * - 요즘 뜨는 곳: 카카오 장소 검색으로 동네 안 카페·음식점을 모으고, 카카오 블로그 검색으로
 *   최근 4주 글 수와 그 전 8주 글 수를 세서 늘어난 곳을 고른다. 위 10곳은 구글 장소로 한 번 더 확인한다.
 * - 많이 찾아가는 곳: 한국관광공사 T맵 운전자 음식점 검색 순위(hot_places_tmap.json, 매달 손으로 옮김)에서
 *   이 동네 안에 있는 곳만.
 * 규칙은 2026-11-24 파일럿(연남·성수)에서 정했다. 숫자는 RULES에 모아 둔다.
 * 여기는 서버 밖과 상관없는 부분(이름 다듬기, 글 세기, 거르기, 영역 안인지)과 가져오기만 둔다.
 *
 * hot_areas.json은 서울시 '주요 121장소 영역' shp에서 뽑았다 (좌표 [경도, 위도], 소수 6자리, 5m 안 점 빼고 RDP 4m).
 */

const DAY = 24 * 60 * 60 * 1000;
const KST = 9 * 60 * 60 * 1000;

const BLOG_URL = 'https://dapi.kakao.com/v2/search/blog';
const CATEGORY_URL = 'https://dapi.kakao.com/v2/local/search/category.json';
const KEYWORD_URL = 'https://dapi.kakao.com/v2/local/search/keyword.json';
const GOOGLE_URL = 'https://places.googleapis.com/v1/places:searchText';
// 구글 키는 우리 웹 주소에서 온 요청만 받게 막아 두었다 (2026-12-09 보안 점검 1번). 앱과 같은 키라서
// 서버도 같은 출처 주소를 붙인다 (lib/services/google_places_service.dart appReferer).
const GOOGLE_REFERER = 'https://course-80961.web.app/';
// 구글 약관상 저장해도 되는 것은 장소 id뿐이다. 평점·리뷰 수는 거르는 데만 쓰고 저장하지 않는다.
const GOOGLE_FIELDS =
  'places.id,places.displayName,places.location,places.rating,places.userRatingCount,places.businessStatus';
const GOOGLE_CLOSED = ['CLOSED_TEMPORARILY', 'CLOSED_PERMANENTLY'];

/** 카카오 분류 코드 → 앱에서 쓰는 묶음 이름 */
const GROUPS = {CE7: '카페', FD6: '음식점'};

/** 고르는 규칙의 숫자 (파일럿에서 정함) */
const RULES = {
  recentDays: 28, // 최근 4주
  baseDays: 84, // 그 전 8주(28~84일 전)까지 본다
  blogPages: 25, // 블로그 검색은 한 쪽 50개씩 25쪽까지
  earlyExitBelow: 3, // 4주 전까지 봤는데 이름 든 최근 글이 3개 미만이면 그만 본다 (후보가 될 수 없다)
  minRecent: 10, // 최근 4주 글 10개 이상이어야 후보
  riseRatio: 1.3, // 평소(그 전 8주의 4주 평균)의 1.3배 이상이면 뜨는 곳
  newDays: 56, // 이름이 든 가장 오래된 글이 8주 안이면 새로 생긴 가게
  maxBoost: 3, // 순서 점수에서 오른 배수는 3배까지만
  chainBranches: 30, // 같은 이름 매장이 전국 30곳 이상이면 체인
  minStrictShare: 0.3, // 동네 이름이 같이 나온 글이 30% 미만이면 다른 뜻으로 쓰이는 이름
  maxBurst: 0.6, // 최근 4주 글의 60% 이상이 한 주에 몰리면 사람 확인
  maxSponsoredShare: 0.3, // 본문 협찬 문구가 30% 이상이면 사람 확인
  minGoogleReviews: 30, // 구글 리뷰 30개 이상 + 최근 4주 글 < 구글 리뷰 수 → 자동 통과
  keepRising: 20, // 뜨는 곳은 20곳까지 저장
  checkTop: 10, // 위 10곳만 협찬 문구·구글 확인 (11~20위는 '구글 확인 전')
  edgeMeters: 100, // 동네 경계 밖 100m까지 넣는다 (성수족발이 경계 바로 밖)
  reportHold: 2, // 30일 안 신고 2건이면 사람 확인
  reportDays: 30,
};

// ── 글자 다듬기 ──

function clean(text) {
  return String(text == null ? '' : text).replace(/\s+/g, ' ').trim();
}

function httpsUrl(url) {
  const u = clean(url);
  return u.startsWith('http://') ? `https://${u.slice(7)}` : u;
}

/** 키가 비었거나 'none'이면 그 서비스는 쓰지 않는다 */
function hasKey(key) {
  const k = clean(key);
  return k.length > 0 && k.toLowerCase() !== 'none';
}

/** 블로그 제목·미리보기의 태그(<b>)를 지우고 자주 나오는 HTML 글자를 푼다 */
function htmlPlain(text) {
  return String(text || '')
    .replace(/<[^>]+>/g, '')
    .replace(/&quot;/g, '"')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&#39;/g, "'");
}

/** 소문자로 바꾸고 글자·숫자만 남긴다 (띄어쓰기·기호 빼기). 이름이 글에 들었는지 볼 때 양쪽에 쓴다. */
function squash(text) {
  return String(text || '').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
}

/** 괄호 부분을 뺀 이름. '수(SOO)' → '수' */
function stripBrackets(name) {
  return clean(String(name || '').replace(/\([^)]*\)|\[[^\]]*\]/g, ' '));
}

/** 글에서 찾을 가게 이름 (괄호를 빼고 붙여 쓴 것). 지점 표시('성수점')는 떼지 않는다 (파일럿 규칙) */
function coreName(name) {
  return squash(stripBrackets(name));
}

/** 주소 두 번째 말 = 구. '서울 성동구 성수동2가 316-55' → '성동구' */
function guOf(address) {
  const parts = clean(address).split(' ');
  return parts.length > 1 ? parts[1] : '';
}

/** '음식점 > 카페 > 커피전문점' → '커피전문점' */
function categoryLeaf(categoryName) {
  const parts = String(categoryName || '').split('>').map((s) => s.trim()).filter(Boolean);
  return parts.length ? parts[parts.length - 1] : '';
}

function round(value, digits) {
  const f = 10 ** digits;
  return Math.round(value * f) / f;
}

/** 한국 날짜 'YYYY-MM-DD' */
function kstDate(now = new Date()) {
  return new Date(now.getTime() + KST).toISOString().slice(0, 10);
}

/** Firestore Timestamp·Date·숫자·글자 → ms (없으면 null) */
function toMillis(value) {
  if (value === null || value === undefined) return null;
  if (typeof value.toMillis === 'function') return value.toMillis();
  if (value instanceof Date) return value.getTime();
  if (typeof value === 'number') return value;
  const t = Date.parse(value);
  return Number.isFinite(t) ? t : null;
}

// ── 협찬 글 (lib/services/sponsored_posts.dart와 같은 규칙) ──
// 카카오 블로그 검색은 글 앞부분(미리보기)만 줘서 이 말들로는 일부만 걸러진다.

const SPONSOR_WORDS = [
  '협찬', '제공받아', '제공 받아', '제공받았', '제공 받았', '원고료', '체험단', '소정의', '업체로부터',
  '광고', '서포터즈', '지원받아', '지원 받아', '지원받았', '무상으로', '초대받아', '초청받아',
  // 체험단·리뷰 플랫폼 이름 (글 첫머리에 배너 문구로 들어가는 경우)
  '슈퍼멤버스', '레뷰', '리뷰노트', '강남맛집체험단', '디너의여왕', '체리뷰',
  '모두의블로그', '서울오빠', '포블로그', '놀러와체험단', '구구다스', '리뷰플레이스',
];

/** "광고 아님", "#협찬X", "체험단 아니에요", "내돈내산"처럼 협찬이 아니라고 밝힌 글 */
const SAYS_NOT_SPONSORED = /(광고|협찬|체험단)\s*(아님|아닙니다|아니에요|아니고|아닌|없음|없는|없이|[xX×❌])|내\s?돈\s?내\s?산/;

/** "내돈내산 아님"처럼 직접 사지 않았다고 밝힌 글 (협찬 글이다) */
const SAYS_NOT_PAID = /내\s?돈\s?내\s?산\s*(아님|아닙니다|아니에요|아니고|아닌|[xX×❌])/;

/** 제목·미리보기에 협찬·광고 표시가 보이는지 (협찬이 아니라고 밝혔으면 아니다) */
function looksSponsored(text) {
  const t = String(text || '');
  if (SAYS_NOT_PAID.test(t)) return true;
  if (SAYS_NOT_SPONSORED.test(t)) return false;
  return SPONSOR_WORDS.some((w) => t.includes(w));
}

/**
 * 위 10곳의 본문 협찬 문구 검색어. 카카오 블로그 검색은 본문 전체에서 찾으므로 '이름 + 구 + 문구'로 찾은 글을
 * 센 글과 주소로 맞춰 본다. '원고료·체험단·협찬'은 검색어가 길면 카카오가 무시해서 거의 모든 글이 걸린다 → 쓰지 않는다.
 */
const SPONSOR_PHRASES = ['제공받아', '제공받았'];

// ── 블로그 글 세기 ──

/** 블로그 검색 한 가게분을 세는 상자 */
function newTally() {
  return {
    pages: 0,
    scanned: 0, // 받은 글 수
    total: 0, // 첫 쪽 meta.total_count
    matched: [], // 84일 안, 이름이 들었고 협찬 표시가 없는 글 {t, url, strict}
    urls: new Set(),
    sponsored: 0,
    oldestNamed: null, // 이름이 든 가장 오래된 글 (84일보다 오래된 것, 협찬 글 포함)
    reachedBase: false, // 84일 전까지 봤는지
    trulyEnded: false, // 검색 결과를 정말 끝까지 봤는지
    earlyExit: false,
  };
}

/**
 * 블로그 검색 한 쪽을 센다. 더 볼지('more') 그만 볼지('stop') 돌려준다.
 * - 84일보다 오래된 글, 가게 이름이 제목·미리보기에 없는 글, 협찬 표시가 보이는 글은 세지 않는다.
 * - 카카오는 검색이 느슨하면(이름을 낱말로 쪼개 찾음) 볼 수 있는 한도에서 is_end를 준다.
 *   그때 본 글 수가 total_count보다 적으면 끝까지 본 것이 아니다 (trulyEnded = false).
 */
function tallyPage(st, data, {core, words = [], nowMs, page, maxPages = RULES.blogPages}) {
  const recentFrom = nowMs - RULES.recentDays * DAY;
  const baseFrom = nowMs - RULES.baseDays * DAY;
  const docs = (data && data.documents) || [];
  const meta = (data && data.meta) || {};
  const areaWords = words.map(squash).filter(Boolean);
  let oldest = null;
  for (const d of docs) {
    const t = Date.parse(d.datetime);
    if (!Number.isFinite(t)) continue;
    if (oldest === null || t < oldest) oldest = t;
    const text = htmlPlain(`${d.title || ''} ${d.contents || ''}`);
    const flat = squash(text);
    if (!core || !flat.includes(core)) continue;
    if (st.oldestNamed === null || t < st.oldestNamed) st.oldestNamed = t;
    if (t < baseFrom) continue;
    if (looksSponsored(text)) {
      st.sponsored++;
      continue;
    }
    const url = String(d.url || '');
    if (url && st.urls.has(url)) continue; // 쪽 사이에 새 글이 올라와 같은 글이 또 나온 경우
    if (url) st.urls.add(url);
    st.matched.push({t, url, strict: areaWords.some((w) => flat.includes(w))});
  }
  st.pages = page;
  st.scanned += docs.length;
  if (page === 1) st.total = Number(meta.total_count) || 0;

  if (docs.length === 0 || meta.is_end) {
    st.trulyEnded = st.scanned >= st.total;
    st.reachedBase = st.trulyEnded || (oldest !== null && oldest < baseFrom);
    return 'stop';
  }
  if (oldest !== null && oldest < baseFrom) {
    st.reachedBase = true;
    return 'stop';
  }
  // 이 쪽까지 4주 전에 닿았으면 최근 4주 글은 다 본 것이다. 너무 적으면 후보가 될 수 없어 그만 본다.
  // (파일럿 규칙은 첫 쪽에서만 봤는데, 검색이 느슨한 가게는 첫 쪽이 며칠 치뿐이라 뒤 쪽에서도 본다. 결과는 같고 요청만 준다)
  if (oldest !== null && oldest < recentFrom) {
    const recent = st.matched.filter((m) => m.t >= recentFrom).length;
    if (recent < RULES.earlyExitBelow) {
      st.earlyExit = true;
      return 'stop';
    }
  }
  return page >= maxPages ? 'stop' : 'more';
}

/** 주별 글 수 12주 (오래된 주 → 이번 주). 이번 주 = 지금부터 7일 전까지 */
function weeklyCounts(times, nowMs) {
  const weeks = new Array(12).fill(0);
  for (const t of times) {
    const k = Math.floor(Math.max(0, nowMs - t) / (7 * DAY));
    if (k < 12) weeks[11 - k]++;
  }
  return weeks;
}

/** 최근 4주 글 중 어느 7일(한국 날짜)에 가장 많이 몰렸는지의 비율 (0~1) */
function burstShare(times) {
  if (times.length === 0) return 0;
  const days = times.map((t) => Math.floor((t + KST) / DAY));
  let best = 0;
  for (const d0 of new Set(days)) {
    best = Math.max(best, days.filter((d) => d >= d0 && d - d0 < 7).length);
  }
  return best / days.length;
}

/** 센 글 → 숫자들 */
function blogStats(st, nowMs) {
  const recentFrom = nowMs - RULES.recentDays * DAY;
  const recentTimes = st.matched.filter((m) => m.t >= recentFrom).map((m) => m.t);
  const strict = st.matched.filter((m) => m.strict).length;
  return {
    recent: recentTimes.length,
    prior: st.matched.length - recentTimes.length,
    weekly: weeklyCounts(st.matched.map((m) => m.t), nowMs),
    burst: burstShare(recentTimes),
    strictShare: st.matched.length ? strict / st.matched.length : 0,
    // 84일 전까지 봤거나 검색을 정말 끝까지 봤어야 평소와 비교할 수 있다
    comparable: st.reachedBase || st.trulyEnded,
    // 검색을 끝까지 봤는데 이름이 든 가장 오래된 글이 8주 안 = 최근에 처음 글이 올라오기 시작한 가게
    isNew: st.trulyEnded && st.oldestNamed !== null && nowMs - st.oldestNamed < RULES.newDays * DAY,
    urls: st.matched.map((m) => m.url).filter(Boolean),
    pages: st.pages,
    sponsored: st.sponsored,
    earlyExit: st.earlyExit,
  };
}

// ── 고르기 ──

/** 최근 4주 ÷ 평소(그 전 8주의 4주 평균). 평소 글이 없으면 null */
function rawRatio(recent, prior) {
  return prior > 0 ? recent / (prior / 2) : null;
}

/** 순서 점수 = 최근 4주 글 수 × 오른 배수(+3으로 눌러서, 최대 3배) */
function riseScore(recent, prior) {
  return recent * Math.min((recent + 3) / (prior / 2 + 3), RULES.maxBoost);
}

/**
 * 후보(최근 4주 10개 이상) 하나를 나눈다. 앞에서 걸린 것 하나로만 센다.
 * chain(체인) → ambiguous(다른 뜻으로 쓰이는 이름) → incomparable(84일 전까지 못 봄) → rising / steady
 */
function classify({branches = 0, strictShare, comparable, recent, prior, isNew}) {
  if (branches >= RULES.chainBranches) return 'chain';
  if (strictShare < RULES.minStrictShare) return 'ambiguous';
  if (!comparable) return 'incomparable';
  const ratio = rawRatio(recent, prior);
  // 새로 생긴 가게는 평소 글이 적어 배수가 흔들리니, 줄고 있지만 않으면(최근 4주 ≥ 그 전) 뜨는 곳으로 본다.
  if (recent >= RULES.minRecent && ((ratio !== null && ratio >= RULES.riseRatio) || (isNew && recent >= prior))) {
    return 'rising';
  }
  return 'steady';
}

// ── 체인 확인 ──

/** 카카오 분류 끝 단계 중 브랜드가 아닌 업종 이름 (이름이 이걸로 시작해도 브랜드로 찾지 않는다) */
const GENERIC = new Set([
  '카페', '커피전문점', '디저트카페', '테마카페', '갤러리카페', '북카페', '애견카페', '키즈카페', '보드카페', '만화카페',
  '베이커리', '제과,베이커리', '도넛', '아이스크림', '떡,한과', '간식', '샌드위치', '샐러드', '브런치', '토스트',
  '술집', '호프,요리주점', '실내포차', '이자카야', '일본식주점', '와인바', '칵테일바', '오뎅바', '전통주점',
  '한식', '양식', '일식', '중식', '분식', '아시아음식', '퓨전요리', '패스트푸드', '뷔페', '치킨', '피자', '햄버거',
  '이탈리안', '프랑스음식', '스페인음식', '태국음식', '베트남음식', '인도음식', '동남아음식', '중국요리', '양꼬치',
  '일본식라면', '돈까스,우동', '초밥,롤', '회', '해물,생선', '육류,고기', '고기', '삼겹살', '갈비', '곱창,막창',
  '족발,보쌈', '국수', '칼국수', '냉면', '국밥', '해장국', '감자탕', '곰탕', '설렁탕', '삼계탕', '찌개,전골', '순대',
  '떡볶이', '김밥', '만두', '죽', '두부', '쌈밥', '한정식', '기사식당', '스테이크,립', '닭요리', '오리', '장어', '족발', '보쌈',
]);

/** 지점 표시 낱말: '성수점', '본점', '직영점', '2호점', '본관', '별관' */
function isBranchToken(token) {
  return /점$/.test(token) || /^(본관|별관|신관|\d+관)$/.test(token);
}

/** 지점 표시에서 지점 이름만: '성수본점'·'성수역점'·'성수점' → '성수', '본점' → '', '별관' → '별관' */
function branchMark(token) {
  return squash(token).replace(/역?(본점|직영점|점)$/, '');
}

/** 동네 이름 낱말인지: '성수', 'in성수', '성수역', '연남동', '성수동2가' (가게 이름 '소문난성수감자탕'은 아니다) */
function isAreaToken(token, words) {
  let rest = squash(token);
  let hit = false;
  for (const w of words || []) {
    const sw = squash(w);
    if (sw && rest.includes(sw)) {
      rest = rest.split(sw).join('');
      hit = true;
    }
  }
  return hit && /^(in|at)?(동|역|길|거리)?\d*(가|동|구)?$/.test(rest);
}

/**
 * 이름을 낱말로 나눠 지점 표시·동네 낱말을 뗀다. (낱말이 하나면 끝의 본점·직영점·N호점·본관·별관만 뗀다)
 * 동네 낱말: '성수'·'in성수'처럼 동네 이름뿐인 낱말, 또는 첫 낱말이 아니면서 동네 이름이 든 낱말('성수팩토리').
 * 첫 낱말은 동네 이름이 들어 있어도 가게 이름이라 남긴다('소문난성수감자탕').
 * kept: 남은 낱말들, base: 남은 이름 붙여 쓴 것, branch: 지점 이름('성수점' → '성수') 없으면 null
 * 예: 'RSG 성수' → RSG / '앤더슨씨 성수점' → 앤더슨씨·성수 / '소문난성수감자탕 별관' → 소문난성수감자탕·별관
 */
function nameParts(name, words) {
  const tokens = stripBrackets(name).split(' ').filter(Boolean);
  if (tokens.length === 0) return {kept: [], base: '', branch: null};
  if (tokens.length === 1) {
    const m = tokens[0].match(/^(.+?)(본점|직영점|\d+호점|본관|별관|신관)$/);
    if (m) return {kept: [m[1]], base: squash(m[1]), branch: branchMark(m[2])};
    return {kept: tokens, base: squash(tokens[0]), branch: null};
  }
  const hasAreaWord = (t) => (words || []).some((w) => squash(w) && squash(t).includes(squash(w)));
  let kept = [];
  let branches = [];
  tokens.forEach((t, i) => {
    if (isBranchToken(t)) branches.push(i);
    else if (!isAreaToken(t, words) && !(i > 0 && hasAreaWord(t))) kept.push(i);
  });
  // 다 빠지면 첫 낱말을 이름으로 ('리치몬드과자점 성산본점' → '리치몬드과자점')
  if (kept.length === 0) {
    kept = [0];
    branches = branches.filter((i) => i !== 0);
  }
  return {
    kept: kept.map((i) => tokens[i]),
    base: squash(kept.map((i) => tokens[i]).join('')),
    branch: branches.length ? branchMark(tokens[branches[0]]) : null,
  };
}

/**
 * 체인 확인에 쓸 브랜드 이름. '스타벅스 성수역점' → '스타벅스', 'RSG 성수' → 'RSG'
 * 동네 낱말을 떼고 남은 것이 업종 이름뿐이면('성수 감자탕' → '감자탕') 동네 낱말을 그대로 둔다.
 */
function brandOf(name, words) {
  const brand = nameParts(name, words).kept.join(' ');
  if (squash(brand).length >= 2 && !GENERIC.has(brand)) return brand;
  const tokens = stripBrackets(name).split(' ').filter(Boolean);
  const noBranch = tokens.length > 1 ? tokens.filter((t) => !isBranchToken(t)) : tokens;
  return (noBranch.length ? noBranch : tokens).join(' ') || brand;
}

/**
 * 체인 확인 검색어. 브랜드 이름에 더해, 카카오 분류 끝 단계가 이름 맨 앞에 있고 업종 이름이 아니면 그것도 찾는다.
 * ('버거킹 플레임그라운드 성수점' + '음식점 > 패스트푸드 > 버거킹' → '버거킹 플레임그라운드', '버거킹')
 */
function brandQueries(place, words) {
  const brand = brandOf(place.name, words);
  const queries = [brand];
  const leaf = place.category || '';
  if (leaf.length >= 2 && !GENERIC.has(leaf) && place.name.startsWith(leaf) && squash(leaf) !== squash(brand)) {
    queries.push(leaf);
  }
  return queries;
}

/** 전국 같은 이름 매장 수: total_count × 첫 쪽 결과 중 이름이 브랜드로 시작하는 비율 */
function branchCount(brand, meta, documents) {
  const docs = documents || [];
  const b = squash(brand);
  if (!docs.length || !b) return 0;
  const same = docs.filter((d) => squash(d.place_name).startsWith(b)).length;
  return Math.round(((Number(meta && meta.total_count) || 0) * same) / docs.length);
}

// ── 구글 장소 확인 ──

/** 구글 이름 비교용: 괄호와 끝의 지점 표시를 떼고 붙여 쓴다 */
function googleNorm(name) {
  let n = stripBrackets(name);
  if (n.includes(' ')) n = n.replace(/\s*(\S*점|본점|직영점)$/, '');
  return squash(n);
}

function bigrams(s) {
  const set = new Set();
  for (let i = 0; i + 1 < s.length; i++) set.add(s.slice(i, i + 2));
  return set;
}

/** 이름이 비슷한지: 한쪽이 다른 쪽에 들었거나 두 글자 묶음이 절반 이상 같다 */
function similarName(a, b) {
  const x = googleNorm(a);
  const y = googleNorm(b);
  if (!x || !y) return false;
  if (Math.min(x.length, y.length) >= 2 && (x.includes(y) || y.includes(x))) return true;
  const A = bigrams(x);
  const B = bigrams(y);
  if (!A.size || !B.size) return false;
  let same = 0;
  for (const g of A) if (B.has(g)) same++;
  return same / (A.size + B.size - same) >= 0.5;
}

function meters(a, b) {
  const rad = (d) => (d * Math.PI) / 180;
  const dLat = rad(b.lat - a.lat);
  const dLng = rad(b.lng - a.lng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLng / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.sqrt(h));
}

/** 구글 검색 결과 중 같은 가게: 100m 안이고 이름이 비슷하거나, 300m 안이고 이름이 같다 */
function googleMatch(place, results) {
  for (const g of results || []) {
    const loc = (g && g.location) || {};
    const d = meters(place, {lat: Number(loc.latitude), lng: Number(loc.longitude)});
    if (!Number.isFinite(d)) continue;
    const gname = (g.displayName && g.displayName.text) || '';
    const sameName = googleNorm(gname) !== '' && googleNorm(place.name) === googleNorm(gname);
    if ((d <= 100 && similarName(place.name, gname)) || (d <= 300 && sameName)) return g;
  }
  return null;
}

/** 자동 통과: 구글에서 찾았고 리뷰 30개 이상, 최근 4주 블로그 글이 구글 리뷰 수보다 적다 */
function autoPass(google, recent) {
  return Boolean(google && google.found && google.reviews >= RULES.minGoogleReviews && recent < google.reviews);
}

/**
 * 사람 확인이 필요한지와 그 이유.
 * - 위 10곳: 자동 통과이고 한 주에 몰리지 않았고(60% 미만) 본문 협찬 문구가 30% 미만이면 auto, 아니면 pending
 * - 11~20위(구글 확인 안 함, sponsoredShare 없음): pending '구글 확인 전'
 * - 30일 안 신고 2건 이상: pending '신고 2건'
 * - 팀원이 정한 것(approved·rejected)은 그대로 둔다 (신고가 있어도).
 *   정한 뒤에 신고가 새로 쌓이면 hotPlaceReported가 그때 pending으로 돌린다.
 * sponsoredShare: 숫자 = 확인함, null = 확인하다 실패, undefined = 확인 안 함(11~20위)
 */
function decideReview({checked, google, recent, burst, sponsoredShare, isNew, decision = null, reportCount = 0}) {
  const reasons = [];
  if (!checked) reasons.push('구글 확인 전');
  else if (!google || !google.found) reasons.push('구글에 없어요');
  else if (!autoPass(google, recent)) reasons.push('구글 리뷰가 적어요');
  if (burst >= RULES.maxBurst) reasons.push('한 주에 몰렸어요');
  if (sponsoredShare === null) reasons.push('협찬 확인 전');
  else if (sponsoredShare !== undefined && sponsoredShare >= RULES.maxSponsoredShare) reasons.push('협찬 문구가 많아요');
  if (reasons.length && isNew) reasons.push('새로 생긴 곳'); // 새로 생긴 곳은 구글 리뷰가 아직 적다
  if (reportCount >= RULES.reportHold) reasons.push('신고 2건');
  const review = decision === 'approved' || decision === 'rejected' ? decision : reasons.length ? 'pending' : 'auto';
  return {review, reasons};
}

/** 지난번 문서에서 팀원이 정한 것 (카카오 id → approved/rejected) */
function decisionsOf(previous) {
  const map = new Map();
  for (const p of (previous && previous.rising) || []) {
    if (p && (p.review === 'approved' || p.review === 'rejected')) map.set(String(p.kakaoId), p.review);
  }
  return map;
}

// ── 신고 ──

/** 30일 안 신고 수 (카카오 id → 신고한 사람 수). 한 사람이 여러 번 해도 한 건 */
function reportCounts(reports, {areaCode = null, nowMs = Date.now(), days = RULES.reportDays} = {}) {
  const since = nowMs - days * DAY;
  const who = new Map();
  (reports || []).forEach((r, i) => {
    if (!r || (areaCode && String(r.areaCode) !== String(areaCode))) return;
    const id = clean(r.kakaoId);
    if (!id) return;
    const t = toMillis(r.createdAt);
    if (t !== null && t < since) return; // 시각이 없으면 막 들어온 것으로 본다
    if (!who.has(id)) who.set(id, new Set());
    who.get(id).add(r.uid ? `u:${r.uid}` : `r:${i}`);
  });
  return new Map([...who].map(([id, set]) => [id, set.size]));
}

/** 신고가 쌓인 가게를 확인 대기로 (거절된 곳은 그대로). 바뀐 게 없으면 null */
function holdReported(rising, kakaoId) {
  let changed = false;
  const next = (rising || []).map((p) => {
    if (!p || String(p.kakaoId) !== String(kakaoId) || p.review === 'rejected') return p;
    const reasons = Array.isArray(p.reasons) ? [...p.reasons] : [];
    if (!reasons.includes('신고 2건')) reasons.push('신고 2건');
    if (p.review === 'pending' && reasons.length === (p.reasons || []).length) return p;
    changed = true;
    return {...p, review: 'pending', reasons};
  });
  return changed ? next : null;
}

// ── 동네 영역 (좌표는 [경도, 위도]) ──

function pointInRing(lng, lat, ring) {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const [xi, yi] = ring[i];
    const [xj, yj] = ring[j];
    if (yi > lat !== yj > lat && lng < ((xj - xi) * (lat - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

/** 영역 안인지 (고리가 여럿이면 홀짝으로 본다: 구멍도 처리) */
function insideArea(polygons, lat, lng) {
  let inside = false;
  for (const ring of polygons || []) if (pointInRing(lng, lat, ring)) inside = !inside;
  return inside;
}

/** 경도·위도를 m로 (동네 크기에서는 평면으로 봐도 된다) */
function toXY(lng, lat, lat0) {
  return [lng * 111320 * Math.cos((lat0 * Math.PI) / 180), lat * 110574];
}

function segmentMeters([px, py], [ax, ay], [bx, by]) {
  const dx = bx - ax;
  const dy = by - ay;
  const len = dx * dx + dy * dy;
  const t = len ? Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / len)) : 0;
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
}

/** 영역 경계까지 거리(m) */
function edgeMeters(polygons, lat, lng) {
  const p = toXY(lng, lat, lat);
  let best = Infinity;
  for (const ring of polygons || []) {
    for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      const a = toXY(ring[j][0], ring[j][1], lat);
      const b = toXY(ring[i][0], ring[i][1], lat);
      best = Math.min(best, segmentMeters(p, a, b));
    }
  }
  return best;
}

/** 영역 안이거나 경계에서 [buffer]m 안 */
function withinArea(polygons, lat, lng, buffer = RULES.edgeMeters) {
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return false;
  return insideArea(polygons, lat, lng) || edgeMeters(polygons, lat, lng) <= buffer;
}

/** 영역을 감싸는 사각형 [서, 남, 동, 북]을 [buffer]m 넓힌 것 */
function areaRect(polygons, buffer = RULES.edgeMeters) {
  let w = Infinity;
  let s = Infinity;
  let e = -Infinity;
  let n = -Infinity;
  for (const ring of polygons || []) {
    for (const [lng, lat] of ring) {
      w = Math.min(w, lng);
      e = Math.max(e, lng);
      s = Math.min(s, lat);
      n = Math.max(n, lat);
    }
  }
  const dLat = buffer / 110574;
  const dLng = buffer / (111320 * Math.cos((((s + n) / 2) * Math.PI) / 180));
  return [w - dLng, s - dLat, e + dLng, n + dLat];
}

/** 사각형을 네 칸으로 */
function splitRect([w, s, e, n]) {
  const mx = (w + e) / 2;
  const my = (s + n) / 2;
  return [
    [w, s, mx, my],
    [mx, s, e, my],
    [w, my, mx, n],
    [mx, my, e, n],
  ];
}

/** 카카오 rect 값 '서,남,동,북' */
function rectParam(rect) {
  return rect.map((v) => v.toFixed(6)).join(',');
}

// ── 많이 찾아가는 곳 (T맵) ──

/**
 * T맵 순위 이름을 동네 안 카카오 장소에서 찾는다.
 * 지점·동네 낱말을 뗀 이름이 같거나, 4글자 이상이면서 한쪽이 다른 쪽에 들어 있어야 한다.
 * (예전에 짧게 줄여 비교했더니 '성수족발'이 다른 족발집과 맞았다)
 * 양쪽 다 지점 표시가 있는데 지점이 다르면('왕십리본점'과 '성수점', '본관'과 '별관') 다른 가게로 본다.
 * 여럿이 맞으면 이름이 똑같은 곳 → 지점이 같은 곳 → 지점 표시가 없는 곳 순서.
 */
function matchTmap(name, places, words) {
  const want = nameParts(name, words);
  if (!want.base) return null;
  const full = squash(stripBrackets(name));
  let best = null;
  for (const p of places || []) {
    const have = nameParts(p.name, words);
    if (!have.base) continue;
    const same = want.base === have.base;
    const longEnough = Math.min(want.base.length, have.base.length) >= 4;
    if (!same && !(longEnough && (want.base.includes(have.base) || have.base.includes(want.base)))) continue;
    if (want.branch !== null && have.branch !== null && want.branch !== have.branch) continue;
    let rank = 4;
    if (squash(stripBrackets(p.name)) === full) rank = 0;
    else if (same && have.branch === want.branch) rank = 1;
    else if (same && have.branch === null) rank = 2;
    else if (same) rank = 3;
    if (!best || rank < best.rank) best = {place: p, rank};
  }
  return best ? best.place : null;
}

/** 이 동네 구의 T맵 순위에서 동네 안 가게만 → {place, localRank, visitorRank} (체인 확인 전) */
function tmapMatches(area, places, tmap) {
  const lists = tmap && tmap.gu && tmap.gu[area.gu];
  if (!lists) return [];
  const byId = new Map();
  for (const [key, field] of [['local', 'localRank'], ['visitor', 'visitorRank']]) {
    (lists[key] || []).forEach((name, i) => {
      const p = matchTmap(name, places, area.words);
      if (!p) return;
      if (!byId.has(p.id)) byId.set(p.id, {place: p, localRank: null, visitorRank: null});
      const entry = byId.get(p.id);
      if (entry[field] === null) entry[field] = i + 1;
    });
  }
  return [...byId.values()];
}

function popularOf({place, localRank, visitorRank}) {
  return {
    name: place.name,
    kakaoId: place.id,
    category: place.category,
    address: place.address,
    roadAddress: place.roadAddress,
    placeUrl: place.placeUrl,
    lat: place.lat,
    lng: place.lng,
    localRank,
    visitorRank,
  };
}

/** 높은 순위 순 (현지인·외지인 중 높은 쪽, 같으면 다른 쪽, 그다음 현지인) */
function byRank(a, b) {
  const best = (p) => Math.min(p.localRank || 99, p.visitorRank || 99);
  const worst = (p) => Math.max(p.localRank || 99, p.visitorRank || 99);
  return best(a) - best(b) || worst(a) - worst(b) || (a.localRank || 99) - (b.localRank || 99);
}

// ── 동네 돌아가기 (hot_places/_meta) ──

/** 오래전에 센 동네부터 (한 번도 안 센 동네가 먼저). 지난번에 실패한 동네는 시도한 때로 뒤로 보낸다. */
function areaOrder(areas, metaAreas) {
  const last = new Map();
  for (const m of metaAreas || []) {
    if (!m || !m.code) continue;
    const t = Math.max(toMillis(m.updatedAt) ?? -Infinity, toMillis(m.triedAt) ?? -Infinity);
    last.set(m.code, t);
  }
  return areas
    .map((a, i) => ({a, i, t: last.has(a.code) ? last.get(a.code) : -Infinity}))
    .sort((x, y) => (x.t === y.t ? x.i - y.i : x.t - y.t))
    .map((x) => x.a);
}

/** _meta의 동네 목록 (hot_areas.json 순서). [code] 동네의 updatedAt·triedAt만 바꾼다. */
function metaAreasAfter(areas, metaAreas, code, {updatedAt = null, triedAt = null} = {}) {
  const prev = new Map((metaAreas || []).filter((m) => m && m.code).map((m) => [m.code, m]));
  return areas.map((a) => {
    const m = prev.get(a.code) || {};
    const entry = {
      code: a.code,
      name: a.name,
      short: a.short,
      gu: a.gu,
      center: a.center,
      updatedAt: m.updatedAt || null,
      triedAt: m.triedAt || null,
    };
    if (a.code === code) {
      if (updatedAt) entry.updatedAt = updatedAt;
      if (triedAt) entry.triedAt = triedAt;
    }
    return entry;
  });
}

// ── 가져오기 ──

/** 이 동네 집계를 멈춰야 하는 오류 (카카오 키 거절 401·403, 계속 막힘 429, 시간 부족) */
class StopError extends Error {
  constructor(message) {
    super(message);
    this.name = 'StopError';
    this.fatal = true;
  }
}

function defaultSleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/** 동시에 [limit]개씩 돌린다. 하나가 던지면 새로 시작하지 않고, 돌던 것이 끝나면 그 오류를 던진다. */
async function mapLimit(items, limit, fn) {
  const results = new Array(items.length);
  let next = 0;
  let failure = null;
  async function worker() {
    while (failure === null && next < items.length) {
      const i = next++;
      try {
        results[i] = await fn(items[i], i);
      } catch (e) {
        if (failure === null) failure = e;
      }
    }
  }
  await Promise.all(Array.from({length: Math.min(limit, items.length)}, worker));
  if (failure !== null) throw failure;
  return results;
}

/**
 * 카카오·구글 요청기. 동시에 [limit]개까지, 요청마다 [delayMs] 쉬고, 429·5xx면 기다렸다(2·4·8초) 다시 한다.
 * - 카카오 401·403(키 거절), 끝까지 429 → StopError (이 동네는 멈춘다)
 * - 구글 401·403·키 오류 400 → 구글만 멈춘다 (남은 곳은 '구글 확인 전')
 * 키는 헤더로만 보내고 오류 글에 넣지 않는다.
 */
function makeClient({
  kakaoKey,
  googleKey,
  fetchFn = fetch,
  limit = 5,
  delayMs = 50,
  sleep = defaultSleep,
  backoffMs = 2000,
  retries = 3,
  deadline = null,
  timeoutMs = 20000, // 응답이 없으면 20초 뒤 끊고 다시 한다
} = {}) {
  let active = 0;
  const waiting = [];
  const calls = {kakao: 0, google: 0};
  const stopped = {kakao: null, google: null};
  const label = {kakao: '카카오', google: '구글'};

  async function slot(fn) {
    if (active >= limit) await new Promise((resolve) => waiting.push(resolve));
    else active++;
    try {
      return await fn();
    } finally {
      if (delayMs > 0) await sleep(delayMs);
      const next = waiting.shift();
      if (next) next();
      else active--;
    }
  }

  function stop(service, message) {
    stopped[service] = message;
    const err = service === 'kakao' ? new StopError(message) : new Error(message);
    err.service = service;
    return err;
  }

  async function send(service, url, init) {
    for (let attempt = 1; ; attempt++) {
      if (stopped[service]) throw stop(service, stopped[service]);
      if (deadline && Date.now() > deadline) throw new StopError('시간이 모자라 멈췄어요');
      let res;
      try {
        res = await slot(async () => {
          calls[service]++;
          const r = await fetchFn(url, {...init, signal: AbortSignal.timeout(timeoutMs)});
          return {status: r.status, ok: r.ok, text: await r.text()};
        });
      } catch (e) {
        if (attempt >= retries) {
          throw new Error(`${label[service]} 연결 실패 (${(e.cause && e.cause.code) || e.name || '오류'})`);
        }
        await sleep(backoffMs * attempt);
        continue;
      }
      if (res.ok) {
        try {
          return JSON.parse(res.text);
        } catch (e) {
          throw new Error(`${label[service]} 응답을 읽지 못했어요`);
        }
      }
      if (res.status === 401 || res.status === 403 || (service === 'google' && res.status === 400 && /api.?key/i.test(res.text))) {
        throw stop(service, `${label[service]} 키가 거절됐어요 (HTTP ${res.status})`);
      }
      if (res.status === 429 || res.status >= 500) {
        if (attempt <= retries) {
          await sleep(backoffMs * 2 ** (attempt - 1));
          continue;
        }
        if (res.status === 429) throw stop(service, `${label[service]} 요청이 계속 막혀요 (HTTP 429)`);
      }
      throw new Error(`${label[service]} 응답 ${res.status}`);
    }
  }

  async function kakao(url, params) {
    if (!hasKey(kakaoKey)) throw new StopError('카카오 키가 없어요');
    const query = new URLSearchParams(Object.entries(params).map(([k, v]) => [k, String(v)])).toString();
    return send('kakao', `${url}?${query}`, {headers: {Authorization: `KakaoAK ${clean(kakaoKey)}`}});
  }

  async function google(body) {
    return send('google', GOOGLE_URL, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Goog-Api-Key': clean(googleKey),
        'X-Goog-FieldMask': GOOGLE_FIELDS,
        'Referer': GOOGLE_REFERER,
      },
      body: JSON.stringify(body),
    });
  }

  return {
    kakao,
    google,
    calls,
    hasGoogle: () => hasKey(googleKey) && !stopped.google,
    googleStopped: () => stopped.google,
    /** 오류로 동네를 멈출 때 아직 도는 요청이 더 나가지 않게 */
    abort: (message) => {
      if (!stopped.kakao) stopped.kakao = message || '멈춤';
      if (!stopped.google) stopped.google = message || '멈춤';
    },
  };
}

/** 카카오 장소 → 우리 모양 */
function toPlace(doc, code) {
  const lat = Number(doc && doc.y);
  const lng = Number(doc && doc.x);
  const name = clean(doc && doc.place_name);
  if (!doc || !doc.id || !name || !Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  const groupCode = GROUPS[doc.category_group_code] ? doc.category_group_code : code;
  return {
    id: String(doc.id),
    name,
    category: categoryLeaf(doc.category_name),
    code: groupCode,
    group: GROUPS[groupCode] || '',
    address: clean(doc.address_name),
    roadAddress: clean(doc.road_address_name),
    phone: clean(doc.phone),
    placeUrl: httpsUrl(doc.place_url),
    lat,
    lng,
  };
}

/**
 * 동네를 감싸는 사각형(경계 밖 100m까지)을 카카오 분류 검색(카페 CE7·음식점 FD6)으로 훑어
 * 영역 안이거나 경계에서 100m 안인 곳을 모은다. 카카오는 한 검색에 45곳까지라 넘치면 4칸으로 나눈다(7번까지).
 */
async function fetchAreaPlaces(client, area, {maxDepth = 7} = {}) {
  const found = new Map();
  async function scan(code, rect, depth) {
    const params = {category_group_code: code, rect: rectParam(rect), size: 15};
    const first = await client.kakao(CATEGORY_URL, {...params, page: 1});
    const total = Number(first.meta && first.meta.total_count) || 0;
    if (total > 45 && depth < maxDepth) {
      await Promise.all(splitRect(rect).map((r) => scan(code, r, depth + 1)));
      return;
    }
    const docs = [...(first.documents || [])];
    let meta = first.meta || {};
    for (let page = 2; page <= 3 && !meta.is_end && docs.length < total; page++) {
      const data = await client.kakao(CATEGORY_URL, {...params, page});
      docs.push(...(data.documents || []));
      meta = data.meta || {};
    }
    for (const d of docs) {
      const p = toPlace(d, code);
      if (p && !found.has(p.id) && withinArea(area.polygons, p.lat, p.lng)) found.set(p.id, p);
    }
  }
  const rect = areaRect(area.polygons);
  await Promise.all(Object.keys(GROUPS).map((code) => scan(code, rect, 0)));
  return [...found.values()].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

/** 가게 하나의 블로그 글 세기: '이름 + 구'를 최신순으로 84일 전까지 (최대 25쪽) */
async function countPosts(client, place, {words, nowMs}) {
  const core = coreName(place.name);
  const st = newTally();
  if (!core) return blogStats(st, nowMs);
  const query = clean(`${stripBrackets(place.name)} ${guOf(place.address)}`);
  for (let page = 1; page <= RULES.blogPages; page++) {
    const data = await client.kakao(BLOG_URL, {query, sort: 'recency', page, size: 50});
    if (tallyPage(st, data, {core, words, nowMs, page}) === 'stop') break;
  }
  return blogStats(st, nowMs);
}

/** 전국 같은 이름 매장 수 (검색어 여럿 중 가장 큰 것) */
async function countBranches(client, place, words) {
  let best = 0;
  for (const query of brandQueries(place, words)) {
    const params = {query, size: 15};
    if (GROUPS[place.code]) params.category_group_code = place.code;
    const data = await client.kakao(KEYWORD_URL, params);
    best = Math.max(best, branchCount(query, data.meta, data.documents));
  }
  return best;
}

/** 센 글 중 본문에 '제공받아/제공받았'이 든 글의 비율 (미리보기에 안 보이는 협찬 글. 최소값이다) */
async function sponsoredShare(client, place, urls, {nowMs, maxPages = 15}) {
  const counted = new Set(urls || []);
  if (counted.size === 0) return 0;
  const base = clean(`${stripBrackets(place.name)} ${guOf(place.address)}`);
  const baseFrom = nowMs - RULES.baseDays * DAY;
  const hits = new Set();
  for (const phrase of SPONSOR_PHRASES) {
    for (let page = 1; page <= maxPages; page++) {
      const data = await client.kakao(BLOG_URL, {query: `${base} ${phrase}`, sort: 'recency', page, size: 50});
      const docs = data.documents || [];
      let oldest = null;
      for (const d of docs) {
        const t = Date.parse(d.datetime);
        if (!Number.isFinite(t)) continue;
        if (oldest === null || t < oldest) oldest = t;
        const url = String(d.url || '');
        if (t >= baseFrom && counted.has(url)) hits.add(url);
      }
      if (!docs.length || (data.meta && data.meta.is_end) || (oldest !== null && oldest < baseFrom)) break;
    }
  }
  return hits.size / counted.size;
}

/** 구글 장소에서 같은 가게 찾기 → {checked, found, id, reviews, closed}. 리뷰 수는 판단에만 쓰고 저장하지 않는다. */
async function googleCheck(client, place) {
  if (!client.hasGoogle()) return {checked: false, found: false};
  try {
    const data = await client.google({
      textQuery: place.name,
      languageCode: 'ko',
      regionCode: 'KR',
      pageSize: 5,
      locationBias: {circle: {center: {latitude: place.lat, longitude: place.lng}, radius: 300}},
    });
    const g = googleMatch(place, (data && data.places) || []);
    if (!g) return {checked: true, found: false};
    return {
      checked: true,
      found: true,
      id: clean(g.id) || null,
      reviews: Number(g.userRatingCount) || 0,
      closed: GOOGLE_CLOSED.includes(g.businessStatus),
    };
  } catch (e) {
    if (e.fatal) throw e;
    return {checked: false, found: false};
  }
}

function hotPlaceOf(place, s, {branches, sponsored, google, review, reasons}) {
  const ratio = rawRatio(s.recent, s.prior);
  return {
    kakaoId: place.id,
    name: place.name,
    category: place.category,
    group: place.group,
    address: place.address,
    roadAddress: place.roadAddress,
    phone: place.phone,
    placeUrl: place.placeUrl,
    lat: place.lat,
    lng: place.lng,
    recent: s.recent,
    prior: s.prior,
    ratio: ratio === null ? null : round(ratio, 1),
    isNew: s.isNew,
    weekly: s.weekly,
    burst: round(s.burst, 2),
    strictShare: round(s.strictShare, 2),
    sponsoredShare: sponsored === null || sponsored === undefined ? null : round(sponsored, 2),
    branches,
    googlePlaceId: (google && google.found && google.id) || null,
    review,
    reasons,
  };
}

/**
 * 동네 하나를 세서 hot_places/{code} 문서를 만든다 (updatedAt은 저장할 때 index.js가 붙인다).
 * - previous: 지난번 문서 (팀원이 정한 approved·rejected를 이어 간다)
 * - reports: 이 동네 신고 문서들 (30일 안 것만 센다)
 * - warnings: 멈추지는 않았지만 알아 둘 것(일부 실패, 구글 키 거절)을 넣어 준다
 * - usage: 요청 수 {kakao, google}를 넣어 준다
 * 카카오 키가 거절되거나 시간이 모자라면 StopError를 던진다 (문서는 만들지 않는다).
 */
async function collectArea(area, {
  kakaoKey,
  googleKey,
  tmap = null,
  previous = null,
  reports = [],
  now = new Date(),
  fetchFn = fetch,
  warnings = [],
  usage = null,
  deadline = null,
  limit = 5,
  delayMs = 50,
  sleep = defaultSleep,
  backoffMs = 2000,
} = {}) {
  if (!hasKey(kakaoKey)) throw new StopError('카카오 키가 없어요');
  const client = makeClient({kakaoKey, googleKey, fetchFn, limit, delayMs, sleep, backoffMs, deadline});
  const nowMs = now.getTime();
  const words = area.words || [];
  try {
    // 1. 동네 안 카페·음식점
    const places = await fetchAreaPlaces(client, area);

    // 2. 가게마다 블로그 글 세기. 몇 곳 실패는 건너뛰고, 많이 실패하면 이 동네는 다음에 다시 한다.
    const stats = new Map();
    let failed = 0;
    await mapLimit(places, limit, async (p) => {
      try {
        stats.set(p.id, await countPosts(client, p, {words, nowMs}));
      } catch (e) {
        if (e.fatal) throw e;
        failed++;
      }
    });
    if (failed > Math.max(5, places.length * 0.1)) throw new Error(`블로그 검색 실패가 많아요 (${failed}곳)`);
    if (failed) warnings.push(`블로그 검색 실패 ${failed}곳 (건너뜀)`);

    // 3. 후보(최근 4주 10개 이상) 체인 확인. T맵 가게와 같이 쓰려고 가게 id로 담아 둔다.
    const branchCache = new Map();
    let branchFailed = 0;
    const branchesOf = async (p) => {
      if (!branchCache.has(p.id)) {
        let n = 0;
        try {
          n = await countBranches(client, p, words);
        } catch (e) {
          if (e.fatal) throw e;
          branchFailed++;
        }
        branchCache.set(p.id, n);
      }
      return branchCache.get(p.id);
    };
    const candidates = places.filter((p) => stats.has(p.id) && stats.get(p.id).recent >= RULES.minRecent);
    await mapLimit(candidates, limit, branchesOf);

    // 4. 나누기
    const funnel = {chain: 0, ambiguous: 0, incomparable: 0, burst: 0, rising: 0, steady: 0};
    let rising = [];
    for (const p of candidates) {
      const s = stats.get(p.id);
      const kind = classify({...s, branches: branchCache.get(p.id)});
      funnel[kind]++;
      if (kind !== 'rising') continue;
      if (s.burst >= RULES.maxBurst) funnel.burst++; // 뜨는 곳 중 한 주에 몰린 곳 (빼지 않고 사람 확인)
      rising.push({place: p, s, score: riseScore(s.recent, s.prior)});
    }
    rising.sort((a, b) => b.score - a.score || b.s.recent - a.s.recent || (a.place.id < b.place.id ? -1 : 1));
    rising = rising.slice(0, RULES.keepRising);

    // 5. 위 10곳: 본문 협찬 문구 + 구글 확인
    await mapLimit(rising.slice(0, RULES.checkTop), limit, async (r) => {
      try {
        r.sponsored = await sponsoredShare(client, r.place, r.s.urls, {nowMs});
      } catch (e) {
        if (e.fatal) throw e;
        r.sponsored = null;
      }
      r.google = await googleCheck(client, r.place);
    });
    if (client.googleStopped()) warnings.push(client.googleStopped());
    rising = rising.filter((r) => !(r.google && r.google.closed)); // 구글에 폐업으로 나오면 뺀다

    // 6. 사람 확인
    const decisions = decisionsOf(previous);
    const reported = reportCounts(reports, {areaCode: area.code, nowMs});
    const hot = rising.map((r) => {
      const {review, reasons} = decideReview({
        checked: Boolean(r.google && r.google.checked),
        google: r.google,
        recent: r.s.recent,
        burst: r.s.burst,
        sponsoredShare: r.sponsored,
        isNew: r.s.isNew,
        decision: decisions.get(r.place.id) || null,
        reportCount: reported.get(r.place.id) || 0,
      });
      return hotPlaceOf(r.place, r.s, {
        branches: branchCache.get(r.place.id) || 0,
        sponsored: r.sponsored,
        google: r.google,
        review,
        reasons,
      });
    });

    // 7. 많이 찾아가는 곳: 이 동네 구의 T맵 순위 중 동네 안 가게, 체인 빼고
    const popular = [];
    for (const m of tmapMatches(area, places, tmap)) {
      if ((await branchesOf(m.place)) >= RULES.chainBranches) continue;
      popular.push(popularOf(m));
    }
    popular.sort(byRank);
    if (branchFailed) warnings.push(`체인 확인 실패 ${branchFailed}곳 (체인 아님으로 봄)`);

    const hasTmap = Boolean(tmap && tmap.gu && tmap.gu[area.gu]);
    return {
      code: area.code,
      name: area.name,
      short: area.short,
      gu: area.gu,
      center: area.center,
      baseDate: kstDate(now),
      scanned: stats.size, // 블로그 글을 센 가게 수
      candidates: candidates.length, // 그중 최근 4주 글 10개 이상
      // funnel: 후보를 chain → ambiguous → incomparable → rising/steady 중 하나로 센다.
      // burst는 rising 중 한 주에 몰린 곳 수 (빼지 않고 사람 확인으로 보낸다)
      funnel,
      rising: hot,
      popular,
      popularMonth: hasTmap ? tmap.month || null : null,
      popularSource: hasTmap ? tmap.source || '' : '',
    };
  } catch (e) {
    client.abort(e.message);
    throw e;
  } finally {
    if (usage) Object.assign(usage, client.calls);
  }
}

module.exports = {
  RULES,
  GOOGLE_FIELDS,
  htmlPlain,
  squash,
  stripBrackets,
  coreName,
  guOf,
  categoryLeaf,
  kstDate,
  toMillis,
  looksSponsored,
  newTally,
  tallyPage,
  weeklyCounts,
  burstShare,
  blogStats,
  rawRatio,
  riseScore,
  classify,
  isBranchToken,
  isAreaToken,
  nameParts,
  brandOf,
  brandQueries,
  branchCount,
  googleNorm,
  similarName,
  googleMatch,
  autoPass,
  decideReview,
  decisionsOf,
  reportCounts,
  holdReported,
  insideArea,
  edgeMeters,
  withinArea,
  areaRect,
  splitRect,
  matchTmap,
  tmapMatches,
  byRank,
  areaOrder,
  metaAreasAfter,
  StopError,
  mapLimit,
  makeClient,
  toPlace,
  fetchAreaPlaces,
  countPosts,
  countBranches,
  sponsoredShare,
  googleCheck,
  collectArea,
};
