// 모임 시나리오 시험용 로컬 서버 (127.0.0.1 전용) — server.py와 같은 일을 node로 (파이썬이 없는 PC용, 2026-12-09)
// GET /sim/<파일> → SIM_DIR/<파일>, 그 밖 GET → WEB_ROOT, POST /save?name=a/b.json → RESULTS_DIR/a/b.json
// 사용: node server.mjs <port> <web_root> <sim_dir> [results_dir]
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';

const [port, webRoot, simDir, resultsArg] = process.argv.slice(2);
const WEB = path.resolve(webRoot);
const SIM = path.resolve(simDir);
const RESULTS = path.resolve(resultsArg ?? path.join(SIM, 'results'));
const TYPES = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json',
  '.wasm': 'application/wasm', '.css': 'text/css', '.png': 'image/png', '.ttf': 'font/ttf', '.otf': 'font/otf',
};
const inside = (root, full) => full === root || full.startsWith(root + path.sep);

http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (req.method === 'POST') {
    const name = url.searchParams.get('name') ?? '';
    const target = path.resolve(RESULTS, name);
    if (url.pathname !== '/save' || !name || !inside(RESULTS, target)) { res.writeHead(400); res.end(); return; }
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      fs.mkdirSync(path.dirname(target), { recursive: true });
      fs.writeFileSync(target, Buffer.concat(chunks));
      console.error(`saved ${name}`);
      res.writeHead(200, { 'Content-Type': 'text/plain' });
      res.end('ok');
    });
    return;
  }
  let p = decodeURIComponent(url.pathname);
  let full;
  if (p.startsWith('/sim/')) {
    full = path.resolve(SIM, p.slice(5));
    if (!inside(SIM, full)) { res.writeHead(403); res.end(); return; }
  } else {
    if (p.endsWith('/')) p += 'index.html';
    full = path.resolve(WEB, '.' + p);
    if (!inside(WEB, full)) { res.writeHead(403); res.end(); return; }
  }
  fs.readFile(full, (err, data) => {
    if (err) { res.writeHead(404); res.end(); return; }
    res.writeHead(200, { 'Content-Type': TYPES[path.extname(full)] ?? 'application/octet-stream', 'Cache-Control': 'no-store' });
    res.end(data);
  });
}).listen(Number(port), '127.0.0.1');
