// 설문 조건 실측 공통 (2026-12-03): 키, 카카오 호출, 앱과 같은 이름 비교·체인 판별
import fs from 'node:fs';

export function loadKeys(definesPath) {
  const o = JSON.parse(fs.readFileSync(definesPath, 'utf8'));
  return { kakao: o.KAKAO_REST_API_KEY, google: o.GOOGLE_PLACES_API_KEY };
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// PlaceInfoService.normalizeName / coreName 과 같다
export const normalizeName = (s) => (s || '').toLowerCase().replace(/[^0-9a-z가-힣]/g, '');
export function coreName(kakaoName) {
  const tokens = kakaoName.trim().split(/\s+/);
  if (tokens.length > 1 && tokens[tokens.length - 1].endsWith('점')) tokens.pop();
  return normalizeName(tokens.join(''));
}

export const plainText = (s) =>
  (s || '')
    .replace(/<[^>]+>/g, '')
    .replace(/&quot;/g, '"')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&#39;/g, "'")
    .replace(/\s+/g, ' ')
    .trim();

export async function kakaoGet(key, path, params) {
  const url = new URL(`https://dapi.kakao.com${path}`);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, String(v));
  for (let a = 0; a < 4; a++) {
    const res = await fetch(url, { headers: { Authorization: `KakaoAK ${key}` } });
    if (res.ok) return res.json();
    if (res.status === 400) return { documents: [], meta: { is_end: true } };
    await sleep(500 * (a + 1));
  }
  throw new Error(`카카오 재시도 초과: ${path}`);
}

// ChainStore.isChain (lib/services/chain_store.dart) 을 그대로 옮긴 것. 목록은 다트 파일에서 읽는다.
export function chainChecker(chainStorePath) {
  const dart = fs.readFileSync(chainStorePath, 'utf8');
  const block = (start, end) => {
    const i = dart.indexOf(start);
    return dart.slice(i, dart.indexOf(end, i));
  };
  const generic = new Set([...block('_generic = <String>{', '};').matchAll(/'([^']+)'/g)].map((m) => m[1]));
  const known = [...block('_known = <String>[', '];').matchAll(/'([^']+)'/g)].map((m) => m[1]);
  const measured = {};
  for (const m of block('_measured = {', '};').matchAll(/'([^']+)':\s*(\d+)/g)) measured[m[1]] = Number(m[2]);
  const squash = (s) => (s || '').replace(/\s+/g, '').toLowerCase();

  function brandOf(name, categoryName) {
    const sq = squash(name);
    if (!sq) return null;
    const first = name.trim().split(/\s+/)[0];
    for (const k of known) {
      if (!sq.startsWith(squash(k))) continue;
      if (k.length >= 3 || first === k) return { name: k, known: true };
      if (first.length > k.length && !/[가-힣]/.test(first[k.length])) return { name: k, known: true };
    }
    const leaf = categoryName.split('>').pop().trim();
    const brand = squash(leaf);
    if (brand.length >= 2 && !generic.has(leaf) && sq.includes(brand)) return { name: leaf, known: false };
    if (name.includes('직영점')) {
      const words = name.trim().split(/\s+/);
      const head = words.length > 1 ? words.slice(0, -1).join(' ') : name.replace('직영점', '').trim();
      if (squash(head).length >= 2) return { name: head, known: false };
    }
    return null;
  }
  return function isChain(name, categoryName) {
    const b = brandOf(name, categoryName);
    if (!b) return false;
    if (b.known) return true;
    const count = measured[squash(b.name)];
    return count == null || count <= 0 || count >= 30;
  };
}
