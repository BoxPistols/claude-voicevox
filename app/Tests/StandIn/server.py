#!/usr/bin/env python3
"""テストと画面確認のための身代わり。VOICEVOX・DeepL・YouTubeの再生ページの役をする。

    python3 server.py [ポート]

ポートを省くと空いているものを使い、番号を1行目に出す。外部とは通信しない。
"""

import io
import json
import math
import re
import struct
import sys
import time
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer
from urllib.parse import parse_qs, urlparse

HERE = Path(__file__).resolve().parent
LOG = []
RATE = 24000

VOICES = [("四国めたん", [("ノーマル", 2)]), ("ずんだもん", [("ノーマル", 3), ("ささやき", 22)]),
          ("春日部つむぎ", [("ノーマル", 8)]), ("玄野武宏", [("ノーマル", 11)]), ("青山龍星", [("ノーマル", 13), ("しっとり", 84)]),
          ("No.7", [("アナウンス", 30)]), ("里石ユカ", [("つぼみ", 126)])]

SCENES = [
    ("今日は、Reactの新しいコンパイラーを紹介します。", "Today, let's look at the new React compiler."),
    ("これまでは、useMemoを手で書いて再描画を減らしていました。", "Until now, we wrote useMemo by hand to reduce re-renders."),
    ("コンパイラーを入れると、この作業が要らなくなります。", "With the compiler, that work simply goes away."),
    ("まず、npmでパッケージを追加します。", "First, add the package with npm."),
    ("次に、設定ファイルを開いて1行だけ書き足します。", "Next, open the config file and add one line."),
    ("これで、キャッシュは自動で管理されます。", "Now the cache is managed automatically."),
    ("実際に動かして、描画の回数を比べてみましょう。", "Let's run it and compare the render counts."),
    ("ボタンを押しても、再描画されるのは1か所だけです。", "When I press the button, only one place re-renders."),
]
SECONDS = 5  # 1場面の長さ


def tone(seconds, pitch=220):
    """声の代わりの音。"""
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1), w.setsampwidth(2), w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(1500 * math.sin(2 * math.pi * pitch * i / RATE)))
                               for i in range(int(seconds * RATE))))
    return out.getvalue()


def captions(language):
    events = []
    for i, scene in enumerate(SCENES):
        text = scene[0 if language == "ja" else 1]
        words = [text] if language == "ja" else re.findall(r"\S+\s*", text)
        step = int(SECONDS * 1000 * 0.9 / len(words))
        events.append({"tStartMs": i * SECONDS * 1000 + 200, "dDurationMs": SECONDS * 1000 - 200,
                       "segs": [{"utf8": w, "tOffsetMs": n * step} for n, w in enumerate(words)]})
    return {"events": events}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, body, kind="application/json", code=200, headers=()):
        if not isinstance(body, bytes):
            body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_GET(self):
        url = urlparse(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/log":
            return self.reply(LOG)
        LOG.append({"path": url.path, "query": query})
        if url.path == "/version":
            return self.reply("0.0.0")
        if url.path in ("/speakers", "/slow/speakers"):
            voices = VOICES
            if url.path == "/slow/speakers":  # 答えが遅く、声が1人だけの接続先
                time.sleep(1)
                voices = VOICES[:1]
            talk = [{"name": n, "speaker_uuid": n, "version": "1", "styles": [
                {"name": s, "id": i, "type": "streaming_talk"} for s, i in styles]} for n, styles in voices]
            return self.reply(talk + [{"name": "歌の人", "styles": [{"name": "歌", "id": 9000, "type": "singing_teacher"}]}])
        if url.path == "/v2/usage":
            return self.key_ok() and self.reply({"character_count": 1200, "character_limit": 500000})
        if url.path == "/api/timedtext":
            # 本物と同じく、印 (exp=xpe) のある動画では、potが無いと中身が空になる
            if "exp" in query and "pot" not in query:
                return self.reply(b"")
            return self.reply(captions("ja" if query.get("tlang") == "ja" else query.get("lang", "ja")))
        if query.get("v", "").startswith("broken") and not any(
                seen["path"] == "/repaired" and seen["query"] == query for seen in LOG):
            self.close_connection = True  # 直した (/repaired) と知らせるまでは、答えずに切る
            return
        if url.path in ("/", "/watch", "/results"):
            return self.reply((HERE / "watch.html").read_bytes(), "text/html; charset=utf-8")
        if url.path in ("/video.mp4", "/parts-video.mp4", "/parts-audio.mp4"):
            return self.video(url.path[1:])
        self.reply({}, code=404)

    do_HEAD = do_GET

    def video(self, name):
        """動画の再生には、範囲を指定した取得への対応が要る。"""
        data = (HERE / name).read_bytes()
        found = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if not found:
            return self.reply(data, "video/mp4", headers=[("Accept-Ranges", "bytes")])
        first = int(found[1])
        last = min(int(found[2] or len(data) - 1), len(data) - 1)
        self.reply(data[first:last + 1], "video/mp4", 206,
                   [("Accept-Ranges", "bytes"), ("Content-Range", "bytes %d-%d/%d" % (first, last, len(data)))])

    def key_ok(self):
        if self.headers.get("Authorization") == "DeepL-Auth-Key secret:fx":
            return True
        self.reply({}, code=403)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        url = urlparse(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        data = json.loads(body) if body else None
        LOG.append({"path": url.path, "query": query, "body": data})
        if url.path in ("/audio_query", "/slow/audio_query"):
            if "読めない" in query["text"]:
                return self.reply({}, code=422)
            return self.reply({"accent_phrases": [], "text": query["text"], "speedScale": 1.0, "pauseLengthScale": 1.0})
        if url.path in ("/synthesis", "/slow/synthesis"):
            time.sleep(0.05)
            return self.reply(tone(max(0.4, len(data["text"]) * 0.16 / data["speedScale"]), 180 + int(query["speaker"]) % 7 * 30),
                              "audio/wav")
        if url.path == "/initialize_speaker":
            return self.reply(b"", code=204)
        if url.path == "/v2/translate":
            return self.key_ok() and self.translate(data)
        self.reply({}, code=404)

    def translate(self, data):
        text = data["text"][0]
        tries = sum(1 for x in LOG if x["path"] == "/v2/translate" and x["body"]["text"] == [text])
        if "BUSY" in text and tries < 3:
            return self.reply({}, code=429)
        if "QUOTA" in text:
            return self.reply({}, code=456)
        if "PLAIN" in text and "custom_instructions" in data:
            return self.reply({}, code=400)
        result = "".join(ja for ja, en in SCENES if en in text) or "訳文です。"
        self.reply({"translations": [{"text": result}]})

    def log_message(self, *_):
        pass


class Server(ThreadingHTTPServer):
    def server_bind(self):
        # 標準の処理は自分の名前を外へ問い合わせるため、Macでは始まるまで30秒以上かかることがある
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


if __name__ == "__main__":
    server = Server(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 0), Handler)
    print(server.server_port, flush=True)
    server.serve_forever()
