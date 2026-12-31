#!/bin/bash
# iPhoneのシミュレーターで試験をして、画面を撮る。GitHub Actionsで使う。
#   ./app/ios/test.sh 保存先
# 動画のページは身代わりを使う。声のデータだけは、本物を配布元から取得する。
set -euo pipefail
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")"

./parts.sh
python3 ../Tests/StandIn/server.py 8765 >/dev/null 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
until curl -sf http://127.0.0.1:8765/version >/dev/null; do sleep 0.2; done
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
    tee -a "$OUT/xcodebuild.log" | grep --line-buffered -E "error:|warning: .*\.swift|^Test Case .*(passed|failed|skipped)|^声づくり|Executed|\*\* |確認: 映像"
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
RESULT=0
# 止まった試験は、途中で打ち切って次へ進む
LIMIT=(-test-timeouts-enabled YES -default-test-execution-time-allowance 480)
run "画面" test-without-building -only-testing:KoekaeUITests "${LIMIT[@]}" || RESULT=1
run "部品" test-without-building -only-testing:KoekaePhoneTests "${LIMIT[@]}" || RESULT=1
# 確認中だけ: 映像が進まない現象がどのくらい起きて、直るかを、処理が混み合う中で繰り返し調べる
sysctl hw.ncpu hw.memsize; yes >/dev/null & LOAD=$!; yes >/dev/null & LOAD="$LOAD $!"
PLAIN=-only-testing:KoekaePhoneTests/PlayerTests/testPictureMovesAfterGoingBackAndForthWithPlainFiles
TEST_RUNNER_KEEP=1 run "くり返し（古いページを残す）" test-without-building "$PLAIN" -test-iterations 12 "${LIMIT[@]}" || true
run "くり返し（片付ける）" test-without-building "$PLAIN" "${PLAIN%WithPlainFiles}" -test-iterations 10 "${LIMIT[@]}" || true
kill $LOAD
exit $RESULT
