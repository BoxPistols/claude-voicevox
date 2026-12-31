"""テスト用の偽エンジン。受け取った 話者・話速・文 を記録する: engine.py <ポート> <名前> <記録先>"""
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

PORT, NAME, LOG = int(sys.argv[1]), sys.argv[2], sys.argv[3]
IDS = {'voicevox': [{'id': 3000, 'type': 'singing_teacher'}, {'id': 3, 'type': 'talk'}], 'aivis': [{'id': 888753760, 'type': 'talk'}]}[NAME]


class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def send(self, body, code=200):
        self.send_response(code); self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        if u.path == '/version': return self.send(b'"0"')
        if u.path == '/speakers': return self.send(json.dumps([{'name': NAME, 'styles': [{'name': 'n', **i} for i in IDS]}]).encode())
        self.send(b'', 405)

    def do_POST(self):
        u = urlparse(self.path); q = parse_qs(u.query)
        body = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        if u.path == '/audio_query': return self.send(json.dumps({'speedScale': 1, 'text': q['text'][0], 'accent_phrases': [{'moras': [{'vowel_length': 0.1 if NAME == 'voicevox' else 0}] * len(q['text'][0])}]}).encode())
        d = json.loads(body)
        with open(LOG, 'a') as f: f.write(f"{NAME} {q['speaker'][0]} {d['speedScale']} {' '.join(d['text'].split())}\n")
        self.send(b'RIFF')


HTTPServer(('127.0.0.1', PORT), H).serve_forever()
