"""vv yt のテスト。VOICEVOX・yt-dlp・afplayは偽物に置き換える。

実行: python3 -m unittest discover tests
"""

import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("vv_yt", str(ROOT / "bin/vv-yt"))
vv_yt = importlib.util.module_from_spec(importlib.util.spec_from_loader("vv_yt", loader))
loader.exec_module(vv_yt)


class ScriptTest(unittest.TestCase):
    def test_splits_by_punctuation_gap_and_ending(self):
        cues = [(0, 1, "これは一文目。次は"), (1, 2, "二文目です"), (2, 3, "三文目"), (5, 6, "四文目")]
        self.assertEqual(vv_yt.to_sentences(cues), ["これは一文目。", "次は二文目です", "三文目", "四文目"])

    def test_splits_after_yone(self):
        cues = [(0, 1, "変わったんですよね"), (1, 2, "これまでは違いました")]
        self.assertEqual(vv_yt.to_sentences(cues), ["変わったんですよね", "これまでは違いました"])

    def test_keeps_names_with_periods(self):
        self.assertEqual(vv_yt.to_sentences([(0, 1, "Next.jsの16.2が出ました。")]), ["Next.jsの16.2が出ました。"])

    def test_long_text_loses_nothing(self):
        text = "あ" * 300 + "、" + "い" * 50
        result = vv_yt.to_sentences([(0, 1, text)])
        self.assertTrue(all(len(s) <= vv_yt.HARD_MAX for s in result))
        self.assertEqual("".join(result), text)

    def test_removes_noise_and_known_speaker_only(self):
        self.assertEqual(vv_yt.clean("[音楽] ずんだもん：こんにちは &amp; <i>どうも</i>"), "こんにちは & どうも")
        self.assertEqual(vv_yt.clean("結論：速い"), "結論：速い")

    def test_rolling_vtt_is_not_repeated(self):
        vtt = ("WEBVTT\n\n00:00:00.000 --> 00:00:02.000 align:start\n今日は\n\n"
               "00:00:02.000 --> 00:00:04.000\n今日は\nReactの<00:00:03.000><c>話です</c>\n")
        self.assertEqual(vv_yt.to_sentences(vv_yt.parse_timed(vtt, True)), ["今日はReactの話です"])

    def test_json3(self):
        raw = json.dumps({"events": [{"tStartMs": 0}, {"tStartMs": 0, "dDurationMs": 1000,
                          "segs": [{"utf8": "テスト"}, {"utf8": "です"}]}, {"segs": [{"utf8": "\n"}]}]})
        self.assertEqual(vv_yt.parse_json3(raw), [(0, 1, "テストです")])

    def test_caption_priority(self):
        pick = vv_yt.pick_caption
        self.assertEqual(pick({"subtitles": {"ja": []}, "automatic_captions": {"ja-orig": []}})[:2], ("ja", False))
        self.assertEqual(pick({"automatic_captions": {"ja": [], "ja-orig": []}})[:2], ("ja-orig", True))
        self.assertIn("自動翻訳", pick({"language": "en", "automatic_captions": {"ja": []}})[2])
        self.assertIsNone(pick({"subtitles": {"live_chat": [], "en": []}}))


class Engine(BaseHTTPRequestHandler):
    speeds, count = [], 0

    def reply(self, body, code=200):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.reply(b'"0.0"')

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        url = urlparse(self.path)
        if url.path == "/audio_query":
            text = parse_qs(url.query)["text"][0]
            return self.reply(b"{}", 422) if "失敗" in text else self.reply(b'{"speedScale": 1}')
        Engine.count += 1
        Engine.speeds.append(json.loads(body)["speedScale"])
        out = io.BytesIO()
        with wave.open(out, "wb") as w:
            w.setnchannels(1), w.setsampwidth(2), w.setframerate(24000)
            w.writeframes(b"\0\0" * 2400)
        self.reply(out.getvalue())

    def log_message(self, *_):
        pass


class CommandTest(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Engine)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        Engine.speeds, Engine.count = [], 0
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.dir = Path(tmp.name)
        self.bin = self.dir / "bin"
        self.bin.mkdir()
        self.tool("player", 'echo "$1" >> "$PLAYED"\nexec sleep "${PLAY_SECONDS:-0}"')
        self.env = {**os.environ, "PATH": "%s:%s" % (self.bin, os.environ["PATH"]), "VV_PLAYER": "player",
                    "VV_HOST": "http://127.0.0.1:%d" % self.server.server_port, "VV_SPEED": "1.5",
                    "VV_CONFIG": str(self.dir / "config.json"), "VV_STATE": str(self.dir / "state"),
                    "VV_CACHE": str(self.dir / "cache"), "PLAYED": str(self.dir / "played")}
        self.text = self.dir / "a.txt"
        self.text.write_text("一つ目です\n二つ目です\n三つ目です\n", encoding="utf-8")

    def tool(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/bash\n" + body + "\n")
        path.chmod(0o755)

    def vv(self, *args):
        return subprocess.run([str(ROOT / "bin/vv"), *map(str, args)], env=self.env, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=30)

    def played(self):
        path = self.dir / "played"
        return path.read_text().splitlines() if path.exists() else []

    def test_plays_in_order_and_reuses_audio(self):
        first = self.vv("yt", self.text)
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual([line.split("\t")[0] for line in first.stdout.splitlines()], ["1", "2", "3"])
        self.assertEqual(Engine.speeds, [1.5] * 3)
        self.vv("yt", self.text)
        self.assertEqual(Engine.count, 3)
        self.assertEqual(self.played()[:3], self.played()[3:])
        self.assertEqual(list((self.dir / "state/queue").iterdir()), [])
        self.assertFalse((self.dir / "state/speak.lock").exists())

    def test_starts_from_the_middle(self):
        self.assertEqual(self.vv("yt", self.text, "--from", 3).stdout, "3\t三つ目です\n")
        self.assertEqual(self.vv("yt", self.text, "--from", 4).returncode, 1)

    def test_exports_and_reports_skipped(self):
        self.text.write_text("一つ目です\n失敗です\n三つ目です\n", encoding="utf-8")
        out = self.dir / "out.wav"
        done = self.vv("yt", self.text, "-o", out)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("1文は合成できず", done.stderr)
        self.assertAlmostEqual(vv_yt.duration(out), 0.2)
        self.assertEqual(self.played(), [])

    def test_cancel_stops_everything(self):
        self.env["PLAY_SECONDS"] = "20"
        process = subprocess.Popen([str(ROOT / "bin/vv"), "yt", str(self.text)], env=self.env,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        deadline = time.time() + 10
        while not self.played() and time.time() < deadline:
            time.sleep(0.05)
        self.vv("cancel")
        _, err = process.communicate(timeout=5)
        self.assertIn("--from 1", err)
        self.assertEqual(len(self.played()), 1)
        self.assertFalse((self.dir / "state/speak.lock").exists())

    def test_url_fetches_caption_once(self):
        self.tool("yt-dlp", r'''echo x >> "$PLAYED.yt"
case "$*" in
  *--load-info-json*)
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    printf '1\n00:00:00,000 --> 00:00:01,000\n字幕です\n' > "${out/\%(ext)s/ja.srt}" ;;
  *) echo '{"id":"x","title":"題名","subtitles":{"ja":[]}}' ;;
esac''')
        url = "https://www.youtube.com/watch?v=x"
        for _ in range(2):
            done = self.vv("yt", url)
            self.assertEqual(done.stdout, "1\t字幕です\n", done.stderr)
        self.assertEqual((self.dir / "played.yt").read_text().count("x"), 2)

    def test_errors_are_explained(self):
        self.assertIn("ファイルでもありません", self.vv("yt", "nothing").stderr)
        self.env["VV_HOST"] = "http://127.0.0.1:9"
        self.assertIn("接続できません", self.vv("yt", self.text).stderr)


if __name__ == "__main__":
    unittest.main()
