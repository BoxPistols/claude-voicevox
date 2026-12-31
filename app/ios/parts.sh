#!/bin/bash
# 声を作るのに使う部品を取り寄せ、アプリに入れる場所へ置く。すでにあるものは取り寄せない。
set -euo pipefail
cd "$(dirname "$0")/VoiceKit"
mkdir -p Frameworks
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT

# get 場所 SHA-256   GitHubから取り寄せ、配布されているものと同じかを確かめる
get() {
  curl -fL --progress-bar -o "$TEMP/file" "https://github.com/$1"
  echo "$2  $TEMP/file" | shasum -a 256 -c - >/dev/null ||
    { echo "Error: ${1##*/}が、途中で切れているか書き換わっています。もう一度試してください" >&2; exit 1; }
}

# 読みを調べる日本語の辞書 (Open JTalk、約100MB)
DICTIONARY=Sources/DeviceVoice/Dictionary
if [ ! -e $DICTIONARY/sys.dic ]; then
  NAME=open_jtalk_dic_utf_8-1.11
  get "r9y9/open_jtalk/releases/download/v1.11.1/$NAME.tar.gz" fe6ba0e43542cef98339abdffd903e062008ea170b04e7e2a35da805902f382a
  tar xzf "$TEMP/file" -C "$TEMP"
  # 途中で止まっても半端なものが残らないよう、目印にしているファイルを最後に移す
  mv "$TEMP/$NAME/sys.dic" "$TEMP"
  mv "$TEMP/$NAME"/* $DICTIONARY/
  mv "$TEMP/sys.dic" $DICTIONARY/
fi

# 声を計算する部品 (VOICEVOX ONNX Runtime、約50MB)
RUNTIME=voicevox_onnxruntime.xcframework
if [ ! -e Frameworks/$RUNTIME ]; then
  get VOICEVOX/onnxruntime-builder/releases/download/voicevox_onnxruntime-1.23.2/voicevox_onnxruntime-ios-xcframework-1.23.2.zip \
    c9c33b2653125441d6a2475194ed7971a908687c0d99d8944337b0ca85ea646d
  unzip -q "$TEMP/file" -d "$TEMP"
  # この版の識別名には「_」が入っていて、iPhoneに入れるアプリでは使えない。配布元が次の版のために決めた名前に直す
  # https://github.com/VOICEVOX/onnxruntime-builder/blob/main/.github/actions/build-xcframework/action.yml
  python3 -I - "$TEMP/$RUNTIME"/*/*.framework/Info.plist <<'PY'
import plistlib, sys
for path in sys.argv[1:]:
    with open(path, "rb") as file: values = plistlib.load(file)
    values["CFBundleIdentifier"] = "jp.hiroshiba.voicevox.voicevox-onnxruntime"
    with open(path, "wb") as file: plistlib.dump(values, file)
PY
  # 署名した後に書き換えられていて、そのままではiOSが読み込みを止めるので、署名し直す。iPhoneに入れるときは、Xcodeがもう一度、自分の署名を付ける
  for framework in "$TEMP/$RUNTIME"/*/*.framework; do
    codesign --force --sign - "$framework" 2>"$TEMP/codesign.log" || { cat "$TEMP/codesign.log" >&2; exit 1; }
  done
  mv "$TEMP/$RUNTIME" Frameworks/
fi
