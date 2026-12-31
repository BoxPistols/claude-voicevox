#!/bin/bash
# 組み立てたアプリを身代わりのページで動かし、画面を撮る。GitHub Actionsで使う。
#   ./app/Tests/screenshots.sh 保存先
set -euo pipefail
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")/.."
APP=$PWD/.build/Koekae.app

python3 Tests/StandIn/server.py 8765 >"$OUT/server.log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
until curl -sf http://127.0.0.1:8765/version >/dev/null; do sleep 0.2; done

# 名前 開くページ 待つ秒数 [起動時の設定...]
shoot() {
  local name=$1 page=$2 seconds=$3; shift 3
  "$APP/Contents/MacOS/Koekae" -homePage "http://127.0.0.1:8765$page" -voicevoxAddress http://127.0.0.1:8765 \
    -aivisAddress http://127.0.0.1:9 -deepLAddress http://127.0.0.1:8765 -ApplePersistenceIgnoreState YES \
    -AppleLanguages '(ja)' "$@" >"$OUT/$name.log" 2>&1 &
  local pid=$!
  sleep "$seconds"
  screencapture -x "$OUT/$name.png" || echo "画面を撮れません" >>"$OUT/$name.log"
  kill -0 $pid 2>/dev/null || { echo "Error: $name で止まりました" >&2; cat "$OUT/$name.log" >&2; exit 1; }
  kill $pid; wait $pid 2>/dev/null || true
}

shoot home / 12
shoot script "/watch?v=japanese001" 14 -panel 台本
shoot voice "/watch?v=japanese001" 14 -panel 声
shoot nocaptions "/watch?v=nocaptions1" 10
shoot off "/watch?v=japanese001" 10 -isOn NO
