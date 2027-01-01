#!/bin/bash
# 入れる手順を最後まで通す。開いたまま新しい版に入れ替える場合も試す。GitHub Actionsで使う。
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "Error: $1" >&2; exit 1; }
[ "${CI:-}" = true ] || fail "入れてあるアプリを入れ替えるので、GitHub Actionsでだけ動かします"

python3 Tests/StandIn/server.py 8765 >/dev/null 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
curl -sf -m 5 --retry 20 --retry-delay 1 --retry-connrefused http://127.0.0.1:8765/version >/dev/null ||
  fail "身代わりのサーバーが動きません。8765番を、ほかのプログラムが使っていないか確かめてください"
# YouTubeを開かないよう、最初のページを身代わりに変えておく
defaults write io.github.boxpistols.koekae homePage http://127.0.0.1:8765/

# 入れて、最初のページが開くまで待つ
install() {
  local before; before=$(visits)
  ./install.sh
  for _ in $(seq 100); do
    [ "$(visits)" -gt "$before" ] && return
    sleep 0.2
  done
  fail "入れたアプリが開きません"
}
visits() { curl -sf http://127.0.0.1:8765/log | python3 -c 'import json, sys; print(sum(x["path"] == "/" for x in json.load(sys.stdin)))'; }

install
old=$(pgrep -x Koekae)
install
new=$(pgrep -x Koekae)
[ "$old" != "$new" ] || fail "前の版が動いたままです"

# ブックマークの「koekae:」が、入れたアプリに届くか
receiver=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.URLForApplicationToOpenURL($.NSURL.URLWithString("koekae:test")).path.js')
[ "$receiver" = /Applications/Koekae.app ] || fail "「koekae:」を受け取るのは $receiver です"
open koekae:test
sleep 2
[ "$(pgrep -x Koekae)" = "$new" ] || fail "「koekae:」を開くと、アプリが止まるか、2つ開きます"
pkill -x Koekae
echo "OK   入れる手順を通りました"
