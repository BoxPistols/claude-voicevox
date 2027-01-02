#!/bin/bash
# iPhoneのシミュレーターで試験をして、画面を撮る。GitHub Actionsで使う。
#   ./app/ios/test.sh 保存先
# 動画のページは身代わりを使う。声のデータだけは、本物を配布元から取得する。
set -euo pipefail
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")"

./parts.sh
python3 ../Tests/StandIn/server.py 8765 >"$OUT/server.log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
curl -sf -m 5 --retry 20 --retry-delay 1 --retry-connrefused http://127.0.0.1:8765/version >/dev/null ||
  { echo "Error: 身代わりのサーバーが動きません" >&2; cat "$OUT/server.log" >&2; exit 1; }
export TEST_RUNNER_STANDIN=http://127.0.0.1:8765 TEST_RUNNER_SHOTS=$OUT

# ふつうの大きさのiPhoneのうち、いちばん新しいiOSのもので動かす。先に消して、初めて入れたときと同じにする
PHONE=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
phones = [([int(n) for n in re.findall(r"\d+", system.split("iOS-")[1])], phone["name"], phone["udid"])
          for system, devices in json.load(sys.stdin)["devices"].items() if "iOS-" in system
          for phone in devices if phone["name"].startswith("iPhone")]
def fitness(phone):
    version, name, _ = phone
    plain, pro = (re.fullmatch(form, name) is not None for form in (r"iPhone \d+", r"iPhone \d+ Pro"))
    return plain or pro, version, plain
version, name, udid = max(phones, key=fitness)
print("使えるiPhone:", ", ".join(f"{name} ({version[0]}.{version[1]})" for version, name, _ in sorted(phones)), file=sys.stderr)
print("動かすもの:", name, "iOS", ".".join(map(str, version)), file=sys.stderr)
print(udid)')

run() {
  echo "== $1 $(date +%T)"; shift
  local result
  set +e
  xcodebuild "$@" -project Koekae.xcodeproj -scheme KoekaePhone -configuration Release -derivedDataPath .build/test \
    -destination "id=$PHONE" ENABLE_TESTABILITY=YES ONLY_ACTIVE_ARCH=YES HOME_PAGE=http://127.0.0.1:8765/ 2>&1 |
    tee -a "$OUT/xcodebuild.log" | grep --line-buffered -E "^(/.*|[a-z]+): (fatal )?error:|^error:|\.swift:[0-9:]+ warning:|^Test Case .*(passed|failed|skipped)|^声づくり|^待ち|^メニュー|Executed|\*\* "
  result=${PIPESTATUS[0]}
  set -e
  return "$result"
}
run "組み立て" build-for-testing
# 初めての起動は、Macの処理を何分も使い切る。同時に進めると組み立てが何倍も遅くなるので、その後にする
echo "== 起動 $(date +%T)"
xcrun simctl shutdown "$PHONE" 2>/dev/null || true
xcrun simctl erase "$PHONE"
xcrun simctl bootstatus "$PHONE" -b >/dev/null

# アプリの画面が止まると、試験の記録も止まる。そのときに、アプリがどこで待っているかを残す
watch_for_stops() {
  set +e
  while sleep 10; do
    [ $(($(date +%s) - $(stat -f %m "$OUT/xcodebuild.log"))) -ge 40 ] || continue
    # 機械ごと遅くなっていないかも残す
    { date +%T; uptime; ps -Aro pcpu,comm | head -6; } >>"$OUT/load.log"
    app=$(pgrep -x KoekaePhone | head -1) && sudo -n sample "$app" 1 -mayDie -file "$OUT/stopped-$(date +%H%M%S).txt"
    sleep 50
  done
}
watch_for_stops >/dev/null 2>&1 &
WATCHER=$!
trap 'kill $SERVER $WATCHER 2>/dev/null || true' EXIT

RESULT=0
# 止まった試験は、途中で打ち切って次へ進む
LIMIT=(-test-timeouts-enabled YES -default-test-execution-time-allowance 480)
run "画面" test-without-building -only-testing:KoekaeUITests "${LIMIT[@]}" || RESULT=1
run "部品" test-without-building -only-testing:KoekaePhoneTests "${LIMIT[@]}" || RESULT=1
if [ $RESULT -ne 0 ] && [ -f "$OUT/load.log" ]; then echo "== 記録が止まったときの、機械の様子"; cat "$OUT/load.log"; fi
exit $RESULT
