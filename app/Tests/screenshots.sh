#!/bin/bash
# 組み立てたアプリを身代わりのページで動かし、画面を撮る。GitHub Actionsで使う。
#   ./app/Tests/screenshots.sh 保存先
set -euo pipefail
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")/.."
APP=$PWD/.build/Koekae.app
if pgrep -x Koekae >/dev/null; then echo "Error: 先に声替えを終了してください" >&2; exit 1; fi

python3 Tests/StandIn/server.py 8765 >"$OUT/server.log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
curl -sf -m 5 --retry 20 --retry-delay 1 --retry-connrefused http://127.0.0.1:8765/version >/dev/null ||
  { echo "Error: 身代わりのサーバーが動きません" >&2; cat "$OUT/server.log" >&2; exit 1; }

# 名前 開くページ 待つ秒数 [起動時の設定...]
shoot() {
  local name=$1 page=$2 seconds=$3; shift 3
  open -n "$APP" --args -homePage "http://127.0.0.1:8765$page" -voicevoxAddress http://127.0.0.1:8765 \
    -aivisAddress http://127.0.0.1:9 -deepLAddress http://127.0.0.1:8765 -ApplePersistenceIgnoreState YES \
    -AppleLanguages '(ja)' "$@"
  sleep "$seconds"
  screencapture -x "$OUT/$name.png"
  pkill -x Koekae || { echo "Error: $name で止まりました" >&2; exit 1; }
  while pgrep -x Koekae >/dev/null; do sleep 0.2; done
}

shoot home / 8
shoot script "/watch?v=japanese001" 14 -panel 台本
shoot voice "/watch?v=japanese001" 14 -panel 声
shoot dark "/watch?v=japanese001" 14 -panel 台本 -appearance ダーク
shoot nocaptions "/watch?v=nocaptions1" 8
shoot off "/watch?v=japanese001" 8 -isOn NO
shoot wide "/watch?v=english0001" 12 -showsPanel NO
shoot noengine "/watch?v=japanese001" 10 -voicevoxAddress http://127.0.0.1:9
# 古い版のVOICEVOXに、選んである声が無い場合
missing=$(printf '{"engine":"voicevox","styleID":999,"speaker":"里石ユカ","style":"つぼみ"}' | xxd -p | tr -d '\n')
shoot novoice "/watch?v=japanese001" 8 -voice "<$missing>"
