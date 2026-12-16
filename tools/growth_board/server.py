"""Run with python3 tools/growth_board/server.py"""
import hashlib
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

BASE = Path(__file__).resolve().parent
ICONS = BASE.parents[1] / 'docs/wiki/图标'
DATA = BASE / 'routes.json'
PORT = int(os.getenv('GROWTH_PORT', '8765'))


def version(raw):
    return '"' + hashlib.sha256(raw).hexdigest() + '"'


class Board(BaseHTTPRequestHandler):
    def send(self, raw, mime='application/json', code=200):
        self.send_response(code)
        self.send_header('Content-Type', mime)
        self.send_header('ETag', version(raw))
        self.send_header('Cache-Control', 'no-cache')
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        if self.path == '/':
            return self.send((BASE / 'index.html').read_bytes(), 'text/html; charset=utf-8')
        if self.path == '/routes.json':
            return self.send(DATA.read_bytes())
        if self.path == '/icons':
            return self.send(json.dumps(sorted(p.stem for p in ICONS.glob('*.png'))).encode())
        name = self.path.rsplit('/', 1)[-1]
        if self.path == '/icons/' + name and name.endswith('.png') and (ICONS / name).is_file():
            return self.send((ICONS / name).read_bytes(), 'image/png')
        self.send_error(404)

    def do_PUT(self):
        host = self.headers.get('Host')
        if (self.path != '/routes.json' or host not in (f'localhost:{PORT}', f'127.0.0.1:{PORT}')
                or self.headers.get('Origin') != 'http://' + host):
            return self.send_error(403)
        if self.headers.get('If-Match') != version(DATA.read_bytes()):
            return self.send_error(412)
        try:
            size = int(self.headers['Content-Length'])
            if not 0 < size <= 5_000_000:
                raise ValueError
            board = json.loads(self.rfile.read(size))
            if not isinstance(board['cycles'], list) or not board['cycles']:
                raise ValueError
            raw = (json.dumps(board, ensure_ascii=False, indent=2) + '\n').encode()
            temp = DATA.with_suffix('.tmp')
            temp.write_bytes(raw)
            temp.replace(DATA)
        except (ValueError, TypeError, KeyError):
            return self.send_error(400)
        return self.send(raw)


if __name__ == '__main__':
    with HTTPServer(('127.0.0.1', PORT), Board) as server:
        print(f'http://127.0.0.1:{PORT}', flush=True)
        server.serve_forever()
