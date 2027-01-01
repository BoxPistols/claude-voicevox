"""vv yt のテスト。VOICEVOX・yt-dlp・afplayは偽物に置き換える。

実行: python3 -m unittest discover tests
"""

import importlib.machinery
import importlib.util
import io
import json
import os
import plistlib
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
        self.assertEqual(vv_yt.clean(">> では始めます (Music)\n>>> どうぞ [ため息]"), "では始めます どうぞ")

    def test_keeps_brackets_and_arrows_in_code(self):
        for code in ("items[0] を x >> 1 でずらす", "[1, 2] を返す", "map[key] と a >>> 2"):
            self.assertEqual(vv_yt.clean(code), code)

    def test_words_stay_apart_in_languages_that_use_spaces(self):
        self.assertEqual(vv_yt.join(["Откройте", "настройки."]), "Откройте настройки.")
        self.assertEqual(vv_yt.join(["Is it?", "Yes."]), "Is it? Yes.")
        self.assertEqual(vv_yt.join(["설정을", "엽니다"]), "설정을 엽니다")
        self.assertEqual(vv_yt.join(["設定を", "開く", "React", "の話"]), "設定を開くReactの話")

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
        foreign = {"language": "en-US", "automatic_captions": {"ja": [], "en-orig": [], "en": []}}
        self.assertIn("自動翻訳", pick(foreign)[2])
        self.assertEqual(pick(foreign, True)[:2], ("en-orig", True))
        self.assertEqual(pick({**foreign, "subtitles": {"en": []}}, True)[:2], ("en", False))
        self.assertEqual(pick({**foreign, "subtitles": {"en": [], "ja": []}}, True)[:2], ("ja", False))
        self.assertIsNone(pick({"subtitles": {"live_chat": [], "en": []}}))


    def test_video_urls_from_shared_text(self):
        same = "https://www.youtube.com/watch?v=abcdefghijk"
        text = ("題名 https://youtu.be/abcdefghijk?si=x\nhttps://m.youtube.com/watch?app=m&v=abcdefghijk&list=PL1\n"
                "https://youtube.com/shorts/abcdefghijk\nhttps://example.com/watch?v=abcdefghijk\n"
                "https://www.youtube.com/@channel https://youtube.com.evil.test/watch?v=abcdefghijk")
        self.assertEqual(vv_yt.video_urls(text), [same] * 3)


    def test_paragraphs_keep_every_word(self):
        cues = [(i, i + 1, "This is sentence %d." % i) for i in range(100)]
        parts = vv_yt.paragraphs(cues)
        self.assertGreater(len(parts), 1)
        self.assertEqual(" ".join(parts), " ".join(c[2] for c in cues))


KEY = "12345678-1234-1234-1234-123456789012:fx"


class Engine(BaseHTTPRequestHandler):
    speeds, queries, count, translations, reject_style, busy = [], [], 0, [], False, 0

    def reply(self, body, code=200):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/v2/usage":
            if self.headers["Authorization"] != "DeepL-Auth-Key " + KEY:
                return self.reply(b"{}", 403)
            return self.reply(b'{"character_count": 1200, "character_limit": 500000}')
        if self.path == "/speakers":
            return self.reply(json.dumps([{"name": "青山龍星", "styles": [{"name": "ノーマル", "id": 13}]}]).encode())
        self.reply(b'"0.0"')

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        url = urlparse(self.path)
        if url.path == "/v2/translate":
            if self.headers["Authorization"] != "DeepL-Auth-Key secret:fx":
                return self.reply(b"{}", 403)
            data = json.loads(body)
            if Engine.reject_style and "custom_instructions" in data:
                return self.reply(b"{}", 400)
            Engine.translations.append(data)
            answer = {"translations": [{"text": "これは訳文です。Reactの話をします。"}]}
            return self.reply(json.dumps(answer).encode())
        if url.path == "/audio_query":
            text = parse_qs(url.query)["text"][0]
            return self.reply(b"{}", 422) if "失敗" in text else self.reply(b'{"speedScale": 1}')
        if Engine.busy:
            Engine.busy -= 1
            return self.reply(b"{}", 503)
        Engine.count += 1
        Engine.speeds.append(json.loads(body)["speedScale"])
        Engine.queries.append({**json.loads(body), "speaker": parse_qs(url.query)["speaker"][0]})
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
        Engine.speeds, Engine.count, Engine.translations, Engine.reject_style, Engine.busy = [], 0, [], False, 0
        Engine.queries = []
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.dir = Path(tmp.name)
        self.bin = self.dir / "bin"
        self.bin.mkdir()
        self.tool("player", 'echo "$1" >> "$PLAYED"\nexec sleep "${PLAY_SECONDS:-0}"')
        self.tool("security", "exit 44")  # 本物のキーチェーンを見ない
        mine = {k: v for k, v in os.environ.items() if not k.startswith(("VV_", "DEEPL_"))}
        host = "http://127.0.0.1:%d" % self.server.server_port
        self.env = {**mine, "PATH": "%s:%s" % (self.bin, os.environ["PATH"]), "VV_PLAYER": "player",
                    "VV_HOST": host, "VV_DEEPL_HOST": host, "VV_SPEED": "1.5",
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

    def test_ignores_pasted_comment(self):
        done = self.vv("yt", self.text, "--script", "#", "台本だけを表示")
        self.assertEqual(done.returncode, 0, done.stderr)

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

    def test_audio_from_another_engine_is_not_mixed_in(self):
        # 話者の番号はエンジンごとに付くので、同じ番号でも別の声になる
        self.vv("yt", self.text)
        another = ThreadingHTTPServer(("127.0.0.1", 0), Engine)
        threading.Thread(target=another.serve_forever, daemon=True).start()
        self.addCleanup(another.server_close)
        self.addCleanup(another.shutdown)
        self.vv("yt", self.text, "-H", "http://127.0.0.1:%d" % another.server_port)
        self.assertEqual(Engine.count, 6)

    def test_check_skips_what_cannot_be_read(self):
        self.text.write_text("一つ目です\n失敗です\n三つ目です\n", encoding="utf-8")
        done = self.vv("yt", self.text, "--check")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("音声 0.2秒", done.stderr)
        self.text.write_text("失敗です\n", encoding="utf-8")
        done = self.vv("yt", self.text, "--check")
        self.assertEqual(done.returncode, 1)
        self.assertIn("1文も合成できませんでした", done.stderr)
        self.assertNotIn("Traceback", done.stderr)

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
  *) echo '{"id":"x","title":"題名","duration":'"${LENGTH:-600}"',"subtitles":{"ja":[]}}' ;;
esac''')
        url = "https://www.youtube.com/watch?v=x"
        for _ in range(2):
            done = self.vv("yt", url)
            self.assertEqual(done.stdout, "1\t字幕です\n", done.stderr)
            self.assertIn("字幕がほとんどありません", done.stderr)
        self.assertEqual((self.dir / "played.yt").read_text().count("x"), 2)
        self.env["LENGTH"] = "3"
        self.assertNotIn("字幕がほとんどありません", self.vv("yt", url, "--refresh").stderr)

    def test_voice_is_separate_from_vv(self):
        config = self.dir / "config.json"
        config.write_text('{"speaker": 3}')
        show = 'import runpy,sys; m=runpy.run_path(sys.argv[1]); print(m["settings"]()["speaker"])'
        ask = lambda: subprocess.run([sys.executable, "-c", show, str(ROOT / "bin/vv-yt")], env=self.env,
                                     stdout=subprocess.PIPE, text=True).stdout.strip()
        self.env.pop("VV_SPEAKER", None)
        self.assertEqual(ask(), "126")
        self.vv("config", "ytSpeaker", 30)
        self.assertEqual(ask(), "30")
        self.vv("config", "ytSpeaker", 0)
        self.assertEqual(ask(), "0")

    def test_saved_voices_are_switched_by_name(self):
        del self.env["VV_SPEED"]
        self.env["VV_AIVIS_HOST"] = self.env["VV_HOST"]
        saved = self.vv("voice", "a", "-s", 13, "--speed", 1.4, "--pitch", -0.03, "--pause", 0.8)
        self.assertEqual(saved.returncode, 0, saved.stderr)
        self.assertIn("青山龍星（ノーマル）", saved.stdout)
        self.vv("voice", "B", "-e", "aivis", "-s", 13, "--intonation", 0.5)
        self.assertEqual([line[:3] for line in self.vv("voice").stdout.splitlines()], ["* A", "  B"])

        def sound(*args):
            """読ませて、エンジンに届いた声の設定を返す"""
            done = self.vv(*args)
            self.assertEqual(done.returncode, 0, done.stderr)
            return Engine.queries[-1]

        tuned = {"speaker": "13", "speedScale": 1.4, "pitchScale": -0.03, "intonationScale": 1.0,
                 "pauseLengthScale": 0.8, "postPhonemeLength": 0.08}
        self.assertEqual(sound("yt", self.text), tuned)
        self.assertEqual(sound("yt", self.text, "--voice", "b"),
                         {**tuned, "speedScale": 1.3, "pitchScale": 0.0, "intonationScale": 0.5, "pauseLengthScale": 1.0, "postPhonemeLength": 0.1})
        self.assertEqual(Engine.count, 6)  # 別の声で作った音声は使い回さない
        self.assertEqual(sound("yt", self.text, "--speed", 2)["speedScale"], 2)
        self.vv("voice", "A", "--speed", 1.6)  # 変えた項目のほかは残る
        self.assertEqual(sound("yt", self.text), {**tuned, "speedScale": 1.6})
        self.vv("voice", "B")
        self.text.write_text("まだ読んでいない文です\n", encoding="utf-8")
        self.assertEqual(sound("yt", self.text)["intonationScale"], 0.5)
        self.env["VV_SPEAKER"] = "3"  # VOICEVOXの番号を、AivisSpeechの声に使わない
        self.text.write_text("もう1つの文です\n", encoding="utf-8")
        self.assertEqual(sound("yt", self.text)["speaker"], "13")
        self.assertEqual(sound("yt", self.text, "--voice", "A")["speaker"], "13")
        del self.env["VV_SPEAKER"]
        self.vv("voice", "off")
        self.assertEqual(sound("yt", self.text), {"speaker": "126", "speedScale": 1.3})
        self.vv("voice", "A", "-e", "aivis", "-s", 13)  # 高さと間は、別の声のアプリには引き継がない
        self.assertRegex(self.vv("voice").stdout, r"(?m)^  A  AivisSpeech .* 1\.6倍$")
        self.vv("voice", "A", "--delete")
        self.assertEqual(list(json.loads((self.dir / "config.json").read_text())["voices"]), ["B"])

    def test_wrong_voices_are_refused(self):
        self.env["VV_AIVIS_HOST"] = "http://127.0.0.1:9"
        for args, reason in ((("voice", "A"), "保存されていません"), (("yt", self.text, "--voice", "A"), "保存されていません"),
                             (("voice", "A", "-s", 99), "話者ID 99 がありません"), (("voice", "A", "-e", "aivis"), "話者IDを指定"),
                             (("voice", "あ", "-s", 13), "英数字"), (("voice", "A", "-s", 13, "--pitch", 3), "-0.15 から 0.15")):
            done = self.vv(*args)
            self.assertNotEqual(done.returncode, 0)
            self.assertIn(reason, done.stderr)
            self.assertNotIn("Traceback", done.stderr)
        self.assertFalse((self.dir / "config.json").exists())
        # 起動していない声のアプリの声も、番号が分かっていれば保存できる
        self.assertIn("話者ID 5", self.vv("voice", "A", "-e", "aivis", "-s", 5).stdout)
        self.assertIn("AivisSpeechに接続できません", self.vv("yt", self.text).stderr)

    def test_deepl_key_is_checked_before_it_is_kept(self):
        # 本物と同じく「security -i」は標準入力の命令を実行する
        self.tool("security", """if [ "$1" = -i ]; then sed 's/.*-w "\\(.*\\)"/\\1/' > "$PLAYED.key"
elif [ -f "$PLAYED.key" ]; then cat "$PLAYED.key"; else exit 44; fi""")
        def register(text):
            return subprocess.run([str(ROOT / "bin/vv"), "deepl"], env=self.env, input=text, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, timeout=30)
        for text, reason in (("\n", "何も入力されていません"), ("短い\n", "ではないようです"), (KEY[:-4] + ":fx\n", "正しくありません")):
            self.assertIn(reason, register(text).stderr)
            self.assertFalse((self.dir / "played.key").exists())
        done = register("  %s \n" % KEY)
        self.assertIn("登録しました", done.stdout, done.stderr)
        self.assertNotIn(KEY, done.stdout + done.stderr)
        self.assertEqual((self.dir / "played.key").read_text().strip(), KEY)
        # 中身の無い登録は、キーが無いのと同じ。気付けるようにする
        (self.dir / "played.key").write_text("\n")
        self.text.write_text("Hello there.\n", encoding="utf-8")
        self.assertIn("キーが空です", self.vv("yt", self.text, "--script").stderr)

    def test_reasons_given_by_youtube(self):
        for message, reason in (("ERROR: [youtube:truncated_id] x: Incomplete YouTube ID", "途中で切れています"),
                                ("ERROR: HTTP Error 429: Too Many Requests", "1時間ほどおいて")):
            self.tool("yt-dlp", "echo '%s' >&2; exit 1" % message)
            done = self.vv("yt", "https://youtu.be/abcdefghij")
            self.assertIn(reason, done.stderr)
            self.assertNotIn("brew upgrade", done.stderr)

    def iphone(self, info='{"title":"題/名","subtitles":{"ja":[]}}', lines=("字幕です",)):
        srt = self.dir / "a.srt"
        srt.write_text("\n".join("%d\n00:00:0%d,000 --> 00:00:0%d,000\n%s\n" % (i, i, i + 1, line)
                                 for i, line in enumerate(lines)), encoding="utf-8")
        self.tool("yt-dlp", r"""case "$*" in
  *--load-info-json*)
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    cp "%s" "${out/\%%(ext)s/ja.srt}" ;;
  *) echo '%s' ;;
esac""" % (srt, info))
        self.tool("afconvert", 'cp "${@: -2:1}" "${@: -1}"')
        self.tool("launchctl", 'echo "$*" >> "$PLAYED.launchctl"')
        self.tool("open", "exit 1")  # 本物のVOICEVOXを起動しない
        self.env.update(VV_IPHONE_DIR=str(self.dir / "icloud"), VV_AGENT_DIR=str(self.dir / "agents"))
        on = self.vv("iphone", "on")
        self.assertEqual(on.returncode, 0, on.stderr)
        return self.dir / "icloud"

    def send(self, folder, text):
        with open(folder / "inbox.txt", "a", encoding="utf-8") as f:
            f.write(text + "\n")
        return self.vv("iphone", "run")

    def test_iphone_makes_each_request_once(self):
        folder = self.iphone()
        url = "https://youtu.be/abcdefghijk?si=1"
        done = self.send(folder, url)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual([p.name[11:] for p in folder.glob("*.m4a")], ["題 名 [abcdefghijk].m4a"])
        self.assertEqual((folder / "inbox.txt").read_text(), url + "\n")
        self.vv("iphone", "run")
        self.assertEqual(Engine.count, 1)
        self.send(folder, url)  # もう一度送れば作り直す
        self.assertEqual(Engine.count, 2)
        self.assertIn("題 名 [abcdefghijk].m4a", self.vv("iphone", "status").stdout)

    def test_iphone_keeps_videos_with_the_same_title_apart(self):
        folder = self.iphone()
        self.send(folder, "https://youtu.be/abcdefghijk https://youtu.be/lmnopqrstuv")
        self.assertEqual(len(list(folder.glob("*.m4a"))), 2)

    def test_iphone_reports_unsupported_video(self):
        folder = self.iphone('{"title":"x","subtitles":{"en":[]}}')
        self.assertEqual(self.send(folder, "https://youtu.be/abcdefghijk").returncode, 1)
        self.assertIn("使える字幕がありません", (folder / "失敗 abcdefghijk.txt").read_text(encoding="utf-8"))
        self.assertEqual(self.vv("iphone", "run").stderr, "")

    def test_iphone_waits_for_voicevox(self):
        folder = self.iphone()
        good, self.env["VV_HOST"] = self.env["VV_HOST"], "http://127.0.0.1:9"
        self.assertEqual(self.send(folder, "https://youtu.be/abcdefghijk").returncode, 1)
        self.assertEqual(list(folder.glob("失敗*")), [])
        self.env["VV_HOST"] = good
        self.assertEqual(self.vv("iphone", "run").returncode, 0)
        self.assertEqual(len(list(folder.glob("*.m4a"))), 1)

    def test_iphone_leaves_no_gaps_while_voicevox_is_busy(self):
        folder = self.iphone(lines=("一つ目です", "二つ目です", "三つ目です"))
        Engine.busy = 1  # すぐに空けば、その回のうちに作れる
        self.assertEqual(self.send(folder, "https://youtu.be/abcdefghijk").returncode, 0)
        Engine.busy = 99
        self.assertIn("混み合っています", self.send(folder, "https://youtu.be/lmnopqrstuv").stderr)
        self.assertEqual(len(list(folder.iterdir())), 2, "抜けのある音声も、失敗の知らせも置かない")
        Engine.busy = 0
        self.assertEqual(self.vv("iphone", "run").returncode, 0)
        made = list(folder.glob("*.m4a"))
        self.assertEqual(len(made), 2, "空いたら、残りもすぐに作る")
        for path in made:
            self.assertAlmostEqual(vv_yt.duration(path), 0.3)

    def test_iphone_stops_when_nothing_can_be_read(self):
        folder = self.iphone(lines=("一つ目です", "失敗です", "失敗です", "失敗です", "五つ目です"))
        done = self.send(folder, "https://youtu.be/abcdefghijk")
        self.assertIn("3文続けて合成できませんでした (HTTP 422)", done.stderr)
        self.assertEqual(list(folder.glob("*.m4a")), [], "途中までの音声を、できあがりとして置かない")

    def test_iphone_agent_is_registered_and_removed(self):
        self.iphone()
        path = self.dir / "agents/com.claude-voicevox.vv-yt.plist"
        plist = plistlib.loads(path.read_bytes())
        self.assertEqual(plist["ProgramArguments"][1:], [str(ROOT / "bin/vv-yt"), "iphone", "run"])
        self.assertIn(str(self.bin), plist["EnvironmentVariables"]["PATH"])
        self.vv("iphone", "off")
        self.assertFalse(path.exists())
        calls = (self.dir / "played.launchctl").read_text()
        self.assertIn("bootstrap gui/", calls)

    def test_translates_foreign_captions_once(self):
        self.text.write_text("So, um, let's talk about React.\nIt is fast.\n", encoding="utf-8")
        self.assertIn("APIキー", self.vv("yt", self.text, "--script").stderr)
        self.env["DEEPL_AUTH_KEY"] = "secret:fx"  # 環境変数のキーは使わない
        self.assertIn("'vv deepl' で登録", self.vv("yt", self.text, "--script").stderr)
        self.assertEqual(Engine.translations, [])
        self.tool("security", "echo wrong")
        self.assertIn("正しくありません", self.vv("yt", self.text, "--script").stderr)
        self.tool("security", "echo secret:fx")
        for _ in range(2):
            done = self.vv("yt", self.text, "--script")
            self.assertEqual(done.stdout, "1\tこれは訳文です。\n2\tReactの話をします。\n", done.stderr)
        self.assertEqual(len(Engine.translations), 1)
        self.assertEqual(Engine.translations[0]["text"], ["So, um, let's talk about React. It is fast."])

    def test_translates_without_style_when_refused(self):
        Engine.reject_style = True
        self.text.write_text("Hello there.\n", encoding="utf-8")
        self.tool("security", "echo secret:fx")
        self.assertIn("これは訳文です。", self.vv("yt", self.text, "--script").stdout)

    def test_errors_are_explained(self):
        self.assertIn("ファイルでもありません", self.vv("yt", "nothing").stderr)
        self.env["VV_HOST"] = "http://127.0.0.1:9"
        self.assertIn("接続できません", self.vv("yt", self.text).stderr)


if __name__ == "__main__":
    unittest.main()
