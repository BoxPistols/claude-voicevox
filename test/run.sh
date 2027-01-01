#!/bin/bash
# 偽のエンジン2つと偽の afplay を相手に、vv・フック・インストーラの動きを確かめる: ./test/run.sh
# 音は鳴らない。実環境の設定にも触れない。
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
for v in ${!VV_@}; do unset "$v"; done   # 使う人の環境変数に結果を左右されないようにする
[ "$(uname)" = Darwin ] && export LC_ALL=en_US.UTF-8 || export LC_ALL=C.UTF-8   # 長さをバイトではなく文字で数える
T=$(mktemp -d); export HOME="$T/home"; mkdir -p "$HOME" "$T/bin"
printf '#!/bin/sh\necho "$1" >> "%s/played"\n' "$T" > "$T/bin/afplay"; chmod +x "$T/bin/afplay"
export PATH="$T/bin:$PATH" LOG="$T/log"; : > "$LOG"; : > "$T/played"
python3 test/engine.py 50921 voicevox "$LOG" & A=$!
python3 test/engine.py 11101 aivis "$LOG" & B=$!
trap 'kill $A $B 2>/dev/null; rm -rf "$T"' EXIT
export VV_CONFIG="$T/c.json" VV_STATE="$T/state" VV_FLAG="$T/on"
for i in $(seq 50); do curl -s -f http://127.0.0.1:50921/version >/dev/null && curl -s -f http://127.0.0.1:11101/version >/dev/null && break; sleep 0.1; done
conf() { echo "{\"speaker\":3,\"speed\":1.3,\"host\":\"$1\",\"aivisHost\":\"http://127.0.0.1:11101\"${2:-}}" > "$VV_CONFIG"; }
UP=http://127.0.0.1:50921; DOWN=http://127.0.0.1:1; NG=0
is() { if [ "$2" = "$3" ]; then echo "ok  $1"; else echo "NG  $1: 期待[$3] 実際[$2]"; NG=1; fi; }
last() { tail -1 "$LOG"; }

conf $UP;   bin/vv "あ"; is "両方起動していれば VOICEVOX" "$(last)" "voicevox 3 1.3 あ"
conf $DOWN; bin/vv "い"; is "VOICEVOX が無ければ AivisSpeech の最初の話者" "$(last)" "aivis 888753760 1.3 い"
conf $DOWN ',"aivisSpeaker":77'; bin/vv "う"; is "AivisSpeech の話者を固定" "$(last)" "aivis 77 1.3 う"
conf $UP ',"engine":"aivis"'; bin/vv "え"; is "engine を固定" "$(last)" "aivis 888753760 1.3 え"
conf $UP;   bin/vv -e aivis -s 5 "お"; is "その回だけ指定" "$(last)" "aivis 5 1.3 お"
conf $DOWN; bin/vv -s 9 "か" 2>/dev/null; is "話者を指定したら別のエンジンへ移らない" "$?" "1"
conf $DOWN ',"engine":"voicevox"'; bin/vv "き" 2>/dev/null; is "voicevox に固定なら移らない" "$?" "1"
conf $UP; bin/vv config engine xxx 2>/dev/null; is "知らないエンジン名は断る" "$?" "1"
bin/vv config speaker abc 2>/dev/null; is "話者に数値以外は断る" "$?" "1"
is "断ったあとも設定は残る" "$(jq -r .speaker "$VV_CONFIG")" "3"
bin/vv -e >/dev/null 2>&1 & P=$!; for _ in $(seq 30); do kill -0 $P 2>/dev/null || break; sleep 0.1; done
if kill $P 2>/dev/null; then R=終わらない; else wait $P; R=$?; fi; is "値の無い -e は断って終わる" "$R" "1"
is "engines の表示" "$(bin/vv engines | tail -1)" "使われる方: VOICEVOX (設定: auto)"

bin/vv voice a -e aivis -s 888753760 --speed 1.6 --pitch -0.03 >/dev/null 2>&1   # 接続先は c.json の aivisHost
bin/vv --voice a "く"; is "保存した声で読む" "$(last)" "aivis 888753760 1.6 く"
bin/vv --voice A --speed 1.1 "け"; is "保存した声の速さだけを変える" "$(last)" "aivis 888753760 1.1 け"
bin/vv "こ"; is "--voice が無ければ、今までの声で読む" "$(last)" "voicevox 3 1.3 こ"
bin/vv --voice z "さ" 2>/dev/null; is "保存していない声は断る" "$?" "1"

L=$(printf 'あ%.0s' $(seq 60))   # 偽の VOICEVOX は1文字0.1秒
conf $UP ',"maxSeconds":2'
bin/vv --short --speed 1 "一つ目の文です。二つ目の文です。三つ目の文です。"; is "目安に近い文までを読む" "$(last)" "voicevox 3 1 一つ目の文です。二つ目の文です。"
bin/vv --short --speed 1 "はい。二つ目の文は少しだけ長くて目安を超えます。"; is "短すぎれば少し超えても次の文まで読む" "$(last)" "voicevox 3 1 はい。二つ目の文は少しだけ長くて目安を超えます。"
bin/vv --short --speed 1 "はい。次の文は、$L"; is "次の文が長ければ読点まで読み足す" "$(last)" "voicevox 3 1 はい。次の文は"
bin/vv --short --speed 1 "短い、$L"; is "1文目が長ければ読点で切る" "$(last)" "voicevox 3 1 短い"
bin/vv --short --speed 1 "$L"; is "読点も無ければ文字数で切る" "$(last)" "voicevox 3 1 ${L:0:20}"
bin/vv --speed 1 "$L"; is "--short が無ければ全部読む" "$(last)" "voicevox 3 1 $L"
bin/vv --short --speed 1 -e aivis "$L"; is "長さを返さないエンジンは拍の数で見積もる" "$(last)" "aivis 888753760 1 ${L:0:16}"
bin/vv sec 15s >/dev/null; is "秒数を変える" "$(bin/vv sec)" "15"
bin/vv sec 0 >/dev/null; bin/vv --short --speed 1 "$L"; is "0 なら制限なし" "$(last)" "voicevox 3 1 $L"
conf $UP; is "既定は8秒" "$(bin/vv sec)" "8"

: > "$T/played"
hook() { printf '%s' "$1" | VV_BIN="$PWD/bin/vv" bash hooks/voicevoice-hook.sh; for _ in $(seq 40); do [ -s "$T/played" ] && break; sleep 0.1; done; }
hook '{"session_id":"s","last_assistant_message":"読まない"}'; is "OFF のあいだは読まない" "$(wc -c < "$T/played" | tr -d ' ')" "0"
touch "$VV_FLAG"
hook '{"session_id":"s","last_assistant_message":"## 結果\n**完了**です"}'; is "本文を直接受け取って読む" "$(last)" "voicevox 3 1.3 結果 完了です"
: > "$T/played"; echo '{"type":"assistant","message":{"content":[{"type":"text","text":"記録から読む"}]}}' > "$T/t.jsonl"
hook "{\"session_id\":\"s\",\"transcript_path\":\"$T/t.jsonl\"}"; is "本文が無い版では記録から読む" "$(last)" "voicevox 3 1.3 記録から読む"

S="$T/settings.json"; echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"node ~/.claude/voice/speak-reply.mjs"}]}]}}' > "$S"; echo '前の控え' > "$S.bak"
OUT=$(VV_SETTINGS="$S" VV_BIN_DIR="$T/b" VV_HOOK_DIR="$T/h" ./install.sh)
is "二重の読み上げを知らせる" "$(printf '%s' "$OUT" | grep -c '二重に読まれます')" "1"
is "前からある控えを上書きしない" "$(cat "$S.bak")" "前の控え"
printf '#!/bin/sh\necho 20260101-000000\n' > "$T/bin/date"; chmod +x "$T/bin/date"; N=$(ls "$S".bak-* | wc -l)
for _ in 1 2; do VV_SETTINGS="$S" VV_BIN_DIR="$T/b" VV_HOOK_DIR="$T/h" ./install.sh >/dev/null; done; rm "$T/bin/date"
is "同じ秒でも控えが増える" "$(($(ls "$S".bak-* | wc -l) - N))" "2"
is "自分のフックは二重と数えない" "$(VV_SETTINGS="$T/s2.json" VV_BIN_DIR="$T/b" VV_HOOK_DIR="$T/speak-reply/h" ./install.sh | grep -c '二重に読まれます')" "0"
VV_SETTINGS="$S" VV_BIN_DIR="$T/b" VV_HOOK_DIR="$T/h" ./uninstall.sh >/dev/null
is "外すのは自分のフックだけ" "$(jq -r '[.hooks.Stop[].hooks[].command] | join(",")' "$S")" "node ~/.claude/voice/speak-reply.mjs"
[ $NG = 0 ] && echo "すべて合格"; exit $NG
