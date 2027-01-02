#!/bin/bash
# 声替え (Koekae) をこのMacで組み立てて、アプリケーションフォルダに入れる。
#
#   ./app/install.sh          組み立てて、入れて、開く
#   ./app/install.sh build    組み立てだけ行い、app/.build/Koekae.app に置く
#
# 新しい版にするときも、git pull の後に同じコマンドを実行する。
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "Error: $1" >&2; exit 1; }

[ "$(uname)" = Darwin ] || fail "macOSでだけ使えます"
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "macOS 14以降が必要です（このMacは$(sw_vers -productVersion)）"
if ! xcrun --find swift >/dev/null 2>&1; then
  echo "組み立てに使うAppleの道具（Command Line Tools）が入っていません。" >&2
  echo "次を実行し、画面の案内に沿って入れてから、もう一度試してください。" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

echo "組み立てています。初回は数分かかります"
swift build -c release --product Koekae
BUILT=.build/Koekae.app
rm -rf "$BUILT"
mkdir -p "$BUILT/Contents/MacOS" "$BUILT/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Koekae" "$BUILT/Contents/MacOS/"
cp Resources/Info.plist "$BUILT/Contents/"
cp -R Resources/Koekae.icns Resources/ja.lproj "$BUILT/Contents/Resources/"
codesign --force --sign - "$BUILT"
[ "${1:-}" = build ] && { echo "OK   app/$BUILT"; exit 0; }

FOLDER=/Applications
[ -w "$FOLDER" ] || { FOLDER="$HOME/Applications"; mkdir -p "$FOLDER"; }
APP="$FOLDER/Koekae.app"
if [ -e "$APP" ]; then
  # 同じ名前の別のアプリを消さないよう、中身を確かめる
  ID=$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist" 2>/dev/null || true)
  [ "$ID" = io.github.boxpistols.koekae ] || fail "$APP は別のアプリです。名前を変えるか移してから、もう一度試してください"
  # 開いたままだと、次に開くときも古い版が出てくる
  while pkill -x Koekae; do sleep 0.2; done
  rm -rf "$APP" || fail "前の版を消せませんでした。Finderで $APP をゴミ箱に入れてから、もう一度試してください"
fi
mv "$BUILT" "$APP"
echo "OK   $APP に入れました"
open "$APP"
