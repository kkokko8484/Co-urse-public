// 블로그 후기에 조건 말이 얼마나 나오나 (2026-12-03)
// 앱의 BlogActivityService.reviewSnippets 와 같은 방식: "가게 이름 + 구 + 조건어"로 카카오 블로그 검색(정확도순 10개),
// 제목+미리보기에 가게 이름 핵심(coreName)이 들어간 글만 그 가게 글로 보고, 그중 조건 표현이 나온 글을 센다.
// 기준 검색(조건어 없이 "가게 이름 + 구", 최신순 50개)으로 그 가게 글이 얼마나 있는지도 센다.
// 사용: node blog.mjs <dart_defines.json> <sample.json> <out blog.json>
import fs from 'node:fs';
import { loadKeys, kakaoGet, sleep, normalizeName, coreName, plainText } from './common.mjs';
import { CONDITIONS, CONDITIONS_BY_KIND } from './conditions.mjs';

const [, , definesPath, samplePath, outPath] = process.argv;
const { kakao } = loadKeys(definesPath);
const sample = JSON.parse(fs.readFileSync(samplePath, 'utf8'));

const yearAgo = new Date(Date.now() - 365 * 24 * 3600 * 1000);
const region = (address) => address.split(' ')[1] ?? '';

// 블로그 검색 한 번 → 그 가게 글만 (제목+미리보기에 이름 핵심이 있는 글)
async function named(place, extra, sort, size) {
  const query = [place.name, region(place.address), extra].filter(Boolean).join(' ');
  const r = await kakaoGet(kakao, '/v2/search/blog', { query, sort, size });
  const core = coreName(place.name);
  return (r.documents ?? [])
    .map((d) => ({
      text: plainText(`${d.title} / ${d.contents}`),
      blog: d.blogname || d.url,
      date: d.datetime ? new Date(d.datetime) : null,
      url: d.url,
    }))
    .filter((d) => d.text && normalizeName(d.text).includes(core));
}

const results = [];
let calls = 0;
for (const place of sample.places) {
  const base = await named(place, '', 'recency', 50);
  calls++;
  const row = {
    id: place.id, kind: place.kind, name: place.name, station: place.station,
    basePosts: base.length, baseRecent: base.filter((d) => d.date && d.date >= yearAgo).length,
    conditions: {},
  };
  for (const c of CONDITIONS_BY_KIND[place.kind]) {
    const spec = CONDITIONS[c];
    await sleep(80);
    const posts = await named(place, spec.q, 'accuracy', 10);
    calls++;
    const hits = [];
    for (const p of posts) {
      const text = spec.clean ? p.text.replace(spec.clean, '') : p.text;
      if (!spec.hit.test(text)) continue;
      const neg = spec.neg ? spec.neg.test(text) : false;
      const pos = !neg && spec.pos ? spec.pos.test(text) : false;
      hits.push({ blog: p.blog, recent: !!(p.date && p.date >= yearAgo), neg, pos, text: text.slice(0, 220) });
    }
    row.conditions[c] = {
      namedPosts: posts.length,
      hits: hits.length,
      bloggers: new Set(hits.map((h) => h.blog)).size,
      posBloggers: new Set(hits.filter((h) => h.pos).map((h) => h.blog)).size,
      negBloggers: new Set(hits.filter((h) => h.neg).map((h) => h.blog)).size,
      recentHits: hits.filter((h) => h.recent).length,
      samples: hits,
    };
  }
  results.push(row);
  const s = Object.entries(row.conditions).map(([c, v]) => `${c}${v.bloggers}`).join(' ');
  console.log(`${place.kind} ${place.name} (글 ${row.basePosts}, 1년 ${row.baseRecent}) ${s}`);
  await sleep(80);
}
fs.writeFileSync(outPath, JSON.stringify({ measuredAt: new Date().toISOString(), calls, results }, null, 1));
console.log(`카카오 블로그 검색 ${calls}번 → ${outPath}`);
