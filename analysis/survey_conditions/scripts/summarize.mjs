// 실측 결과 모으기 (2026-12-03): 블로그 언급 비율(느슨한 기준·엄격한 기준), Google Atmosphere 항목, 둘이 맞는지
// 사용: node summarize.mjs <blog.json> <google.json> <out summary.json>
//       node summarize.mjs <blog.json> <google.json> - --label <종류> <조건> [개수]   (엄격 기준 글 표본을 화면에만)
import fs from 'node:fs';
import { normalizeName, coreName } from './common.mjs';
import { CONDITIONS, listTitle } from './conditions.mjs';

const [, , blogPath, googlePath, outPath, flag, kindArg, condArg, nArg] = process.argv;
const blog = JSON.parse(fs.readFileSync(blogPath, 'utf8')).results;
const google = JSON.parse(fs.readFileSync(googlePath, 'utf8'));
const g = Object.fromEntries(google.results.map((r) => [r.id, r]));
const pct = (a, b) => (b ? `${Math.round((a / b) * 100)}%` : '-');
const median = (xs) => {
  const s = [...xs].sort((a, b) => a - b);
  return s.length ? s[Math.floor(s.length / 2)] : 0;
};

// 글 하나 다시 판단 (지금 conditions.mjs 표현으로): 조건 얘기가 맞는지, 엄격(제목에 가게 이름, 모음·일기 글 아님), 된다/안 된다
function judge(row, cond, h) {
  const spec = CONDITIONS[cond];
  const text = spec.clean ? h.text.replace(spec.clean, '') : h.text;
  const title = h.title ?? text.split(' / ')[0];
  const hit = spec.hit.test(text);
  const strict = hit && normalizeName(title).includes(coreName(row.name)) && !listTitle.test(title);
  const neg = hit && spec.neg ? spec.neg.test(text) : false;
  const pos = hit && !neg && spec.pos ? spec.pos.test(text) : false;
  return { hit, strict, neg, pos };
}
function placeStats(row, cond) {
  const c = row.conditions[cond];
  const js = c.samples.map((h) => ({ h, ...judge(row, cond, h) }));
  const bloggers = (f) => new Set(js.filter(f).map((x) => x.h.blog)).size;
  return {
    loose: bloggers((x) => x.hit),
    strict: bloggers((x) => x.strict),
    strictPos: bloggers((x) => x.strict && x.pos),
    strictNeg: bloggers((x) => x.strict && x.neg),
    js,
  };
}

// 엄격 기준 글 표본 (저장하지 않고 화면에만). 가게마다 한 글씩, 순서를 섞어서.
if (flag === '--label') {
  const n = Number(nArg || 10);
  const picks = [];
  for (const row of blog.filter((r) => r.kind === kindArg)) {
    if (!row.conditions[condArg]) continue;
    const x = placeStats(row, condArg).js.find((j) => j.strict);
    if (x) picks.push(`[${x.neg ? '안 됨' : x.pos ? '됨' : '언급'}] ${row.name} | ${x.h.text.slice(0, 200)}`);
  }
  // 섞기 (같은 결과가 나오게 고정 씨앗)
  let seed = 7;
  const rand = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
  picks.sort(() => rand() - 0.5);
  console.log(`엄격 기준 글이 있는 가게 ${picks.length}곳 중 ${Math.min(n, picks.length)}곳`);
  console.log(picks.slice(0, n).join('\n'));
  process.exit(0);
}

const summary = { kinds: {}, google: {}, agree: {} };
for (const kind of ['카페', '식사']) {
  const rows = blog.filter((r) => r.kind === kind);
  const n = rows.length;
  console.log(`\n## 블로그: ${kind} ${n}곳 (그 가게 이름이 든 글, 최신 50개 중 가운데값 ${median(rows.map((r) => r.basePosts))}개, 최근 1년 글 0개 ${rows.filter((r) => r.baseRecent === 0).length}곳)`);
  console.log('조건 | 느슨: 언급 1명+ | 엄격: 언급 1명+ | 엄격: 된다고 함 | 엄격: 안 된다고 함 | 엄격: 한쪽으로만 말함');
  summary.kinds[kind] = { places: n, conditions: {} };
  for (const cond of Object.keys(rows[0].conditions)) {
    const ss = rows.map((r) => placeStats(r, cond));
    const loose = ss.filter((s) => s.loose >= 1).length;
    const strict = ss.filter((s) => s.strict >= 1).length;
    const pos = ss.filter((s) => s.strictPos >= 1).length;
    const neg = ss.filter((s) => s.strictNeg >= 1).length;
    const decided = ss.filter((s) => (s.strictPos >= 1) !== (s.strictNeg >= 1)).length;
    summary.kinds[kind].conditions[cond] = { loose, strict, pos, neg, decided };
    console.log(`${cond} | ${loose} (${pct(loose, n)}) | ${strict} (${pct(strict, n)}) | ${pos} (${pct(pos, n)}) | ${neg} (${pct(neg, n)}) | ${decided} (${pct(decided, n)})`);
  }
}

// 블로그 글이 네이버 플레이스 '편의시설' 줄을 옮겨 적은 경우 (단체석·주차·무선인터넷·화장실 구분 등이 한 줄에, 가게가 직접 넣은 값)
// 미리보기는 220자까지만 저장했으므로 실제보다 적게 잡힌다.
const amenityLine = /편의\s*시설\s*[:：]?\s*([^📍⏰☎🅿🚗※]{0,90})/;
const amenityWords = ['단체', '주차', '발렛', '무선', '화장실', '반려', '유아', '예약', '포장', '배달', '지역화폐', '장애인', '대기', '흡연', '콘센트'];
for (const kind of ['카페', '식사']) {
  const rows = blog.filter((r) => r.kind === kind);
  const lines = [];
  for (const r of rows) {
    let found = null;
    for (const cond of Object.keys(r.conditions)) {
      for (const x of placeStats(r, cond).js) {
        const m = x.strict && x.h.text.match(amenityLine);
        if (m) found = found ?? m[1];
      }
    }
    if (found != null) lines.push(found);
  }
  const words = Object.fromEntries(amenityWords.map((w) => [w, lines.filter((l) => l.includes(w)).length]).filter(([, n]) => n > 0));
  summary.kinds[kind].amenityLine = { places: lines.length, words };
  console.log(`\n${kind}: 엄격 기준 글 미리보기에 '편의시설' 줄이 나온 가게 ${lines.length}/${rows.length} (${pct(lines.length, rows.length)}), 그 줄에 든 말: ${JSON.stringify(words)}`);
}

// Google
const fields = ['goodForGroups', 'parkingOptions', 'restroom', 'reservable', 'outdoorSeating', 'goodForChildren', 'allowsDogs', 'servesDessert', 'servesCoffee', 'paymentOptions', 'accessibilityOptions'];
const truthy = (v) => (v && typeof v === 'object' ? Object.values(v).some((x) => x === true) : v === true);
for (const kind of ['카페', '식사']) {
  const rows = google.results.filter((r) => r.kind === kind);
  const found = rows.filter((r) => r.found);
  console.log(`\n## Google: ${kind} ${rows.length}곳 중 찾음 ${found.length}곳, 리뷰 수 가운데값 ${median(found.map((r) => r.reviews))}`);
  console.log('항목 | 값이 있음 | true(또는 하나라도 true) | false');
  summary.google[kind] = { places: rows.length, found: found.length, fields: {} };
  for (const f of fields) {
    const has = found.filter((r) => r[f] != null);
    const t = has.filter((r) => truthy(r[f])).length;
    summary.google[kind].fields[f] = { has: has.length, true: t, false: has.length - t };
    console.log(`${f} | ${has.length} (${pct(has.length, rows.length)}) | ${t} | ${has.length - t}`);
  }
}

// 블로그(엄격, 한쪽으로만 말한 곳) vs Google 값
const pairs = [
  ['카페', '단체', 'goodForGroups'], ['식사', '단체석', 'goodForGroups'],
  ['카페', '주차', 'parkingOptions'], ['식사', '주차', 'parkingOptions'],
  ['카페', '화장실', 'restroom'], ['식사', '화장실', 'restroom'],
  ['카페', '아이랑', 'goodForChildren'], ['식사', '아이랑', 'goodForChildren'],
];
console.log('\n## 블로그(엄격, 된다·안 된다 한쪽만) vs Google');
for (const [kind, cond, field] of pairs) {
  let both = 0;
  let same = 0;
  const diff = [];
  for (const r of blog.filter((x) => x.kind === kind)) {
    const gv = g[r.id]?.[field];
    if (!r.conditions[cond] || gv == null) continue;
    const s = placeStats(r, cond);
    const b = s.strictPos >= 1 && s.strictNeg === 0 ? true : s.strictNeg >= 1 && s.strictPos === 0 ? false : null;
    if (b == null) continue;
    both++;
    if (b === truthy(gv)) same++;
    else diff.push(`${r.name}(블로그 ${b ? '됨' : '안 됨'}, Google ${truthy(gv) ? '됨' : '안 됨'})`);
  }
  summary.agree[`${kind}-${cond}`] = { both, same };
  console.log(`${kind} ${cond} ↔ ${field}: 둘 다 말한 곳 ${both}, 같음 ${same}${diff.length ? ` / 다름: ${diff.join(', ')}` : ''}`);
}
if (outPath && outPath !== '-') fs.writeFileSync(outPath, JSON.stringify(summary, null, 1));
