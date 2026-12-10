// 정확도 확인용 (2026-12-03): 엄격 기준 글이 있는 가게 중 몇 곳을 골라 같은 검색을 다시 하고,
// 제목과 조건어 앞뒤 글을 화면에만 보여 준다 (사람이 읽고 맞는 근거인지 매긴다. 저장하지 않음).
// 사용: node label.mjs <dart_defines.json> <sample.json> <blog.json> <종류> <조건> [개수]
import fs from 'node:fs';
import { loadKeys, kakaoGet, sleep, normalizeName, coreName, plainText } from './common.mjs';
import { CONDITIONS, listTitle } from './conditions.mjs';

const [, , definesPath, samplePath, blogPath, kind, cond, nArg] = process.argv;
const { kakao } = loadKeys(definesPath);
const places = Object.fromEntries(JSON.parse(fs.readFileSync(samplePath, 'utf8')).places.map((p) => [p.id, p]));
const rows = JSON.parse(fs.readFileSync(blogPath, 'utf8')).results.filter((r) => r.kind === kind && r.conditions[cond]?.hits > 0);
const spec = CONDITIONS[cond];
const n = Number(nArg || 10);

let seed = 11;
const rand = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
rows.sort(() => rand() - 0.5);

let shown = 0;
for (const row of rows) {
  if (shown >= n) break;
  const place = places[row.id];
  const query = [place.name, place.address.split(' ')[1], spec.q].join(' ');
  const r = await kakaoGet(kakao, '/v2/search/blog', { query, sort: 'accuracy', size: 10 });
  const core = coreName(place.name);
  for (const d of r.documents ?? []) {
    const title = plainText(d.title);
    let body = plainText(d.contents);
    if (spec.clean) body = body.replace(spec.clean, '');
    if (!normalizeName(title).includes(core) || listTitle.test(title)) continue;
    const m = body.match(spec.hit);
    if (!m) continue;
    const at = m.index;
    const window = body.slice(Math.max(0, at - 70), at + 80);
    const neg = spec.neg?.test(body) ?? false;
    const pos = !neg && (spec.pos?.test(body) ?? false);
    console.log(`[${neg ? '안 됨' : pos ? '됨' : '언급'}] ${place.name} | 제목: ${title.slice(0, 60)}\n    …${window}…`);
    shown++;
    break;
  }
  await sleep(100);
}
