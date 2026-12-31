#!/bin/bash
# 声を作るときに使う日本語の辞書 (Open JTalk、約100MB) を取り寄せ、アプリに入れる場所へ置く。
set -euo pipefail
cd "$(dirname "$0")/VoiceKit/Sources/DeviceVoice"
[ -e Dictionary/sys.dic ] && exit 0

NAME=open_jtalk_dic_utf_8-1.11
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT
curl -fL --progress-bar -o "$TEMP/dictionary.tar.gz" "https://github.com/r9y9/open_jtalk/releases/download/v1.11.1/$NAME.tar.gz"
echo "fe6ba0e43542cef98339abdffd903e062008ea170b04e7e2a35da805902f382a  $TEMP/dictionary.tar.gz" | shasum -a 256 -c - >/dev/null ||
  { echo "Error: 辞書のファイルが、途中で切れているか書き換わっています。もう一度試してください" >&2; exit 1; }
tar xzf "$TEMP/dictionary.tar.gz" -C "$TEMP"
# 途中で止まっても半端なものが残らないよう、目印にしているファイルを最後に移す
mv "$TEMP/$NAME/sys.dic" "$TEMP"
mv "$TEMP/$NAME"/* Dictionary/
mv "$TEMP/sys.dic" Dictionary/
