"""모임 시나리오 시험용 로컬 서버 (127.0.0.1 전용)

GET  /sim/<파일>  → SIM_DIR/<파일> (scenarios.json)
GET  그 밖        → WEB_ROOT (flutter build web 결과)
POST /save?name=a/b.json → RESULTS_DIR/a/b.json 에 본문 저장 (RESULTS_DIR 기본값: SIM_DIR/results)
사용: python server.py <port> <web_root> <sim_dir> [results_dir]
"""
import http.server
import os
import sys
import urllib.parse

PORT = int(sys.argv[1])
WEB_ROOT = os.path.abspath(sys.argv[2])
SIM_DIR = os.path.abspath(sys.argv[3])
RESULTS = os.path.abspath(sys.argv[4]) if len(sys.argv) > 4 else os.path.join(SIM_DIR, "results")


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=WEB_ROOT, **kwargs)

    def translate_path(self, path):
        parsed = urllib.parse.urlparse(path).path
        if parsed.startswith("/sim/"):
            rel = urllib.parse.unquote(parsed[len("/sim/"):])
            full = os.path.abspath(os.path.join(SIM_DIR, rel))
            if full.startswith(SIM_DIR):
                return full
        return super().translate_path(path)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path != "/save":
            self.send_error(404)
            return
        name = urllib.parse.parse_qs(parsed.query).get("name", [""])[0]
        target = os.path.abspath(os.path.join(RESULTS, name))
        if not name or not target.startswith(RESULTS):
            self.send_error(400)
            return
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as f:
            f.write(body)
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.end_headers()
        self.wfile.write(b"ok")

    def log_message(self, fmt, *args):
        if self.command == "POST":
            sys.stderr.write("saved %s\n" % self.path)


if __name__ == "__main__":
    http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
