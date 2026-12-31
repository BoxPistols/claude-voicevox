#!/bin/bash
# iPhoneのシミュレーターで試験をして、画面を撮る。GitHub Actionsで使う。
#   ./app/ios/test.sh 保存先
# 動画のページは身代わりを使う。声のデータだけは、本物を配布元から取得する。
set -euo pipefail
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")"

./dictionary.sh
python3 ../Tests/StandIn/server.py 8765 >/dev/null 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
until curl -sf http://127.0.0.1:8765/version >/dev/null; do sleep 0.2; done
export TEST_RUNNER_STANDIN=http://127.0.0.1:8765 TEST_RUNNER_SHOTS=$OUT

# いちばん新しいiOSの、ふつうの大きさのiPhoneで動かす。先に消して、初めて入れたときと同じにする
PHONE=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = [([int(n) for n in re.findall(r"\d+", system.split("iOS-")[1])], bool(re.fullmatch(r"iPhone \d+", d["name"])), d["name"], d["udid"])
         for system, devices in json.load(sys.stdin)["devices"].items() if "iOS-" in system for d in devices if d["name"].startswith("iPhone")]
version, _, name, udid = max(found)
print(name, "iOS", ".".join(map(str, version)), file=sys.stderr)
print(udid)')
xcrun simctl shutdown "$PHONE" 2>/dev/null || true
xcrun simctl erase "$PHONE"
xcrun simctl bootstatus "$PHONE" -b >/dev/null

run() {
  echo "== $1"; shift
  local result
  set +e
  xcodebuild "$@" -project Koekae.xcodeproj -scheme KoekaePhone -configuration Release -derivedDataPath .build/test \
    -destination "id=$PHONE" ENABLE_TESTABILITY=YES ONLY_ACTIVE_ARCH=YES HOME_PAGE=http://127.0.0.1:8765/ 2>&1 |
    tee -a "$OUT/xcodebuild.log" | grep -E "error:|warning: .*\.swift|^Test Case .*(passed|failed|skipped)|^声づくり|Executed|\*\* "
  result=${PIPESTATUS[0]}
  set -e
  return "$result"
}
run "組み立て" build-for-testing
RESULT=0
run "画面" test-without-building -only-testing:KoekaeUITests || RESULT=1
run "部品" test-without-building -only-testing:KoekaePhoneTests || RESULT=1
exit $RESULT
