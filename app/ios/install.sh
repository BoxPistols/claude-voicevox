#!/bin/bash
# 声替えのiPhone版をこのMacで組み立てて、つないだiPhoneに入れる。
#
#   ./app/ios/install.sh
#
# 無料のApple Accountで入れると、7日で開けなくなる。同じコマンドをもう一度実行すると、続きから使える。
# チームが複数あるときは、TEAM=番号 ./app/ios/install.sh で選べる。
set -euo pipefail
cd "$(dirname "$0")"

# 次にすることを見せて終わる
stop() { printf '%s\n' "" "$@" >&2; exit 1; }

[ "$(uname)" = Darwin ] || stop "macOSでだけ使えます"
mkdir -p .build
LOG=$PWD/.build/install.log
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT

# --- Xcode ---
if ! xcodebuild -version >/dev/null 2>&1; then
  # Command Line Toolsだけが選ばれているときは、アプリケーションフォルダのXcodeを使う
  XCODE=/Applications/Xcode.app
  [ -d "$XCODE" ] || stop "Xcodeが入っていません。App Storeから入れて一度開き、もう一度試してください。" \
    "  https://apps.apple.com/jp/app/xcode/id497799835"
  export DEVELOPER_DIR=$XCODE/Contents/Developer
fi
if ! { xcodebuild -version && xcodebuild -checkFirstLaunchStatus; } >/dev/null 2>&1; then
  stop "Xcodeの準備が終わっていません。Xcodeを一度開き、画面の案内を最後まで進めてから、もう一度試してください。"
fi
VERSION=$(xcodebuild -version | awk 'NR == 1 { print $2 }')
[ "${VERSION%%.*}" -ge 16 ] || stop "Xcode 16以降が必要です（入っているのは${VERSION}）。App Storeで新しくしてください。"

# iPhone向けに組み立てる部品は、Xcodeとは別に取り寄せる
get_platform() {
  echo "Xcodeに、iPhone向けの部品（iOS、約8GB）が入っていません。"
  local answer=
  read -r -p "取り寄せますか？ 時間がかかります。[y/N] " answer || true
  [ "$answer" = y ] || stop "Xcodeの「Settings…」→「Components」で「iOS」を入れてから、もう一度試してください。"
  xcodebuild -downloadPlatform iOS
}
grep -q '^iOS ' <<<"$(xcrun simctl list runtimes 2>/dev/null)" || get_platform

# --- つないだiPhone ---
xcrun devicectl list devices --json-output "$TEMP/devices.json" >/dev/null 2>&1 || true
python3 - "$TEMP/devices.json" >"$TEMP/phone" <<'PY' || true
import json, sys
def value(device, group, key): return (device.get(group) or {}).get(key) or ""
phones = [d for d in json.load(open(sys.argv[1]))["result"]["devices"] if value(d, "hardwareProperties", "deviceType") == "iPhone"
          and value(d, "connectionProperties", "pairingState") == "paired"
          and value(d, "connectionProperties", "tunnelState") != "unavailable"]
phones.sort(key=lambda d: value(d, "connectionProperties", "transportType") != "wired") # ケーブルでつないだものを先にする
for phone in phones[:1]:
    print(value(phone, "hardwareProperties", "udid"), value(phone, "deviceProperties", "osVersionNumber") or "0",
          value(phone, "deviceProperties", "developerModeStatus") or "unknown", value(phone, "deviceProperties", "name"), sep="\n")
PY
{ read -r PHONE && read -r OS && read -r MODE && read -r NAME; } <"$TEMP/phone" ||
  stop "iPhoneが見つかりません。" \
    "1. iPhoneをケーブルでMacにつなぎ、ロックを外す" \
    "2. iPhoneに「このコンピュータを信頼しますか？」と出たら「信頼」を押す" \
    "3. もう一度、同じコマンドを実行する"
echo "入れる先: ${NAME}（iOS ${OS}）"
[ "${OS%%.*}" -ge 17 ] || stop "iOS 17以降が必要です。"
[ "$MODE" != disabled ] || stop "iPhoneの「デベロッパモード」がオフです。" \
  "1. iPhoneの「設定」→「プライバシーとセキュリティ」→「デベロッパモード」をオンにする" \
  "2. 案内に沿って再起動し、ロックを外して「オンにする」を押す" \
  "3. もう一度、同じコマンドを実行する" \
  "項目が見当たらないときは、つないだままXcodeを開き、メニューの「Window」→「Devices and Simulators」を一度開いてください。"

# --- 自分のApple Account ---
account="Xcodeに、自分のApple Accountを登録してください。無料のもので使えます。
1. Xcodeを開き、メニューの「Xcode」→「Settings…」→「Apple Accounts」（古い版では「Accounts」）を開く
2. 「＋」から「Apple Account」を選び、iPhoneで使っているApple Accountで入る
3. もう一度、同じコマンドを実行する"
# 「番号 名前」を1行ずつ出す。Xcodeの設定に、登録したアカウントのチームが入っている。無ければ、前に作った証明書から読む
teams() {
  python3 - 2>/dev/null <<'PY' | grep . && return
import plistlib, subprocess
def settings(name): return plistlib.loads(subprocess.run(["defaults", "export", name, "-"], capture_output=True).stdout or plistlib.dumps({}))
def words(value):
    if isinstance(value, str): return {value}
    inside = value.values() if isinstance(value, dict) else value if isinstance(value, list) else []
    return set().union(*map(words, inside))
places = [settings("com.apple.dt.Xcode"), settings("com.apple.dt.xcodebuild")]
# 登録を消したアカウントのチームも残っていることがあるので、今あるアカウントのものを優先する
accounts = words(places[0].get("DVTDeveloperAccountManagerAppleIDLists"))
teams = {}
for place in places:
    for key in ("IDEProvisioningTeamByIdentifier", "IDEProvisioningTeams"): # 後のほうは、Xcode 16.1までの置き場所
        for account, items in place.get(key, {}).items():
            for team in items:
                teams[team["teamID"]] = account in accounts, team.get("teamName", "") + ("（無料）" if team.get("isFreeProvisioningTeam") else "")
for number, (is_current, name) in teams.items():
    if is_current or not any(now for now, _ in teams.values()): print(number, name)
PY
  security find-certificate -a -c "Apple Development" -p 2>/dev/null | awk -v place="$TEMP/certificate" '/BEGIN/ { n++ } { print > (place n) }'
  for file in "$TEMP"/certificate*; do
    openssl x509 -in "$file" -noout -checkend 0 >/dev/null 2>&1 || continue
    openssl x509 -in "$file" -noout -subject -nameopt multiline | sed -n 's/^ *organizationalUnitName *= //p'
  done | sort -u
}
if [ -z "${TEAM:-}" ]; then
  TEAMS=$(teams) || true
  [ -n "$TEAMS" ] || stop "$account"
  [ "$(wc -l <<<"$TEAMS")" -eq 1 ] || stop "Apple Accountのチームが複数あります。使うものを選んで、その下のコマンドを実行してください。" \
    "個人で使うものは「Personal Team」です。会社のチームは使わないでください。" "" \
    "$(while read -r number name; do printf '%s\n  TEAM=%s ./app/ios/install.sh\n' "${name:-$number}" "$number"; done <<<"$TEAMS")"
  TEAM=${TEAMS%% *}
fi

# --- 組み立てて、入れる ---
./parts.sh
build() {
  xcodebuild build -quiet -project Koekae.xcodeproj -scheme KoekaePhone -configuration Release -derivedDataPath .build/xcode \
    -destination "platform=iOS,id=$PHONE" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    DEVELOPMENT_TEAM="$TEAM" KOEKAE_SUFFIX=".$TEAM" >"$LOG" 2>&1
}
# うまくいかなかった理由に合わせて、次にすることを見せる
explain() {
  if grep -qiE "No Account|No signing certificate|session has expired|log in" "$LOG"; then stop "$account"; fi
  if grep -qiE "locked|unlock|busy|preparing" "$LOG"; then
    stop "iPhoneの準備が終わっていません。ロックを外し、1分ほど待ってから、もう一度試してください。" "全体の記録: $LOG"
  fi
  stop "$1" "$(grep -iE "error|reason" "$LOG" | sort -u | head -5)" "全体の記録: $LOG"
}
echo "組み立てています。初回は数分かかります。iPhoneはつないだまま、ロックを外しておいてください"
echo "途中でMacのログインパスワードを聞かれたら、入力して「常に許可」を押してください"
build || { grep -q "is not installed" "$LOG" && get_platform && build; } || explain "組み立てに失敗しました。"

APP=.build/xcode/Build/Products/Release-iphoneos/KoekaePhone.app
ID=$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")
xcrun devicectl device install app --device "$PHONE" "$APP" >"$LOG" 2>&1 || explain "iPhoneに入れられませんでした。"
LIMIT=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw - 2>/dev/null || true)
echo "OK   ${NAME}に「声替え」を入れました"
[ -z "$LIMIT" ] || echo "     $(date -j -u -f %Y-%m-%dT%H:%M:%SZ "$LIMIT" +%s | xargs -I{} date -r {} "+%-m月%-d日 %H:%M")まで開けます。過ぎたら、同じコマンドで入れ直してください"

xcrun devicectl device process launch --device "$PHONE" "$ID" >"$LOG" 2>&1 || cat <<'END'

iPhoneの「声替え」を開いてください。「信頼されていないデベロッパ」と出たときは、次の順に許可します。
1. iPhoneの「設定」→「一般」→「VPNとデバイス管理」を開く
2. 「デベロッパApp」にある自分のApple Accountを押し、「信頼」を押す
END
