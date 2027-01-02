#!/bin/bash
# voicevoice hook - Claude Code の最終応答を VOICEVOX / AivisSpeech で読み上げる
#
# Stop / SubagentStop フックから呼ばれる。OFF 時はファイル1個見て即終了。
# 同一セッションの新しい応答は古い読み上げを打ち切り、
# 別セッション (別ターミナル) の読み上げとは順番待ちで直列化される。

FLAG="${VV_FLAG:-$HOME/.voicevoice_enabled}"
[ -f "$FLAG" ] || exit 0

# インストーラが下の for 行のプレースホルダを実際の配置先へ置換する。
# 未置換のまま (リポジトリから直接実行した) 場合は候補から外す。
VV=""
for p in "${VV_BIN:-}" "__VV_PATH__" "$HOME/.local/bin/vv" "$(command -v vv)"; do
  case "$p" in __*__) continue ;; esac
  [ -n "$p" ] && [ -x "$p" ] && VV="$p" && break
done
[ -z "$VV" ] && exit 0

JQ=$(command -v jq || echo /opt/homebrew/bin/jq)
[ -x "$JQ" ] || exit 0

MAXLEN=${VV_MAXLEN:-500}

PAYLOAD=$(cat)
TRANSCRIPT=$(printf '%s' "$PAYLOAD" | "$JQ" -r '.transcript_path // empty' 2>/dev/null)
SESSION=$(printf '%s' "$PAYLOAD" | "$JQ" -r '.session_id // "default"' 2>/dev/null)

# 新しい Claude Code は応答の本文を直接渡す。無い版では transcript から取り出す
TEXT=$(printf '%s' "$PAYLOAD" | "$JQ" -r '.last_assistant_message // empty | strings' 2>/dev/null)

if [ -z "$TEXT" ] && [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ]; then
  # transcript (JSONL) から最後の assistant テキストを取り出す
  TEXT=$("$JQ" -rs '
    [ .[]
      | select(.type == "assistant")
      | [ .message.content[]? | select(.type == "text") | .text ]
      | join("\n")
      | select(length > 0)
    ] | last // empty
  ' "$TRANSCRIPT" 2>/dev/null)
elif [ -z "$TEXT" ]; then
  TEXT=$(printf '%s' "$PAYLOAD" | "$JQ" -r '.messages[-1].content // empty' 2>/dev/null)
fi

[ -z "$TEXT" ] && exit 0

# 読み上げに向かない記法を除去する
TEXT=$(printf '%s' "$TEXT" | perl -0777 -pe '
  s/```.*?```//gs;                      # コードブロック
  s/`([^`]*)`/$1/g;                     # インラインコード
  s/!?\[([^\]]*)\]\([^)]*\)/$1/g;       # リンク・画像
  s{https?://\S+}{リンク}g;             # 生 URL
  s/^\s*#{1,6}\s*//gm;                  # 見出し
  s/^\s*[-*+]\s+/、/gm;                 # 箇条書き
  s/\*\*([^*]*)\*\*/$1/g;               # 強調
  s/^\s*\|.*\|\s*$//gm;                 # 表
  s/[*_>|]//g;
  s/\n{2,}/\n/g;
  s/[ \t]+/ /g;
')
TEXT=$(printf '%s' "$TEXT" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
[ -z "$TEXT" ] && exit 0

# 要約フィルタ (任意)。VV_SUMMARIZER にコマンドを設定すると
# 標準入力でテキストを渡し、標準出力を読み上げ対象にする。
if [ -n "$VV_SUMMARIZER" ] && [ ${#TEXT} -gt "$MAXLEN" ]; then
  SUMMARY=$(printf '%s' "$TEXT" | eval "$VV_SUMMARIZER" 2>/dev/null)
  [ -n "$SUMMARY" ] && TEXT="$SUMMARY"
fi

if [ ${#TEXT} -gt "$MAXLEN" ]; then
  TEXT="${TEXT:0:$MAXLEN}。以下省略。"
fi

# 同じセッションの古い読み上げは打ち切る (他セッションには触れない)
"$VV" cancel --tag "$SESSION" >/dev/null 2>&1

"$VV" --short --tag "$SESSION" "$TEXT" >/dev/null 2>&1 &

exit 0
