#!/bin/bash
# 読み上げ前に長文を要約するフィルタの参考実装。
# 標準入力でテキストを受け取り、要約を標準出力へ返す。
#
# 使い方 (Claude Code のフックに読ませる場合):
#   export VV_SUMMARIZER="/path/to/claude-voicevox/examples/summarize-openai.sh"
#
# 必要な環境変数:
#   OPENAI_API_KEY  OpenAI の API キー
#   VV_SUMMARY_LEN  要約後の目標文字数 (既定 200)
#
# 注意:
#   - 読み上げのたびに API を呼ぶため、課金とレイテンシが発生する。
#   - 応答本文が外部サービスへ送信される。業務利用では送信先の可否を必ず確認すること。
#   - 失敗したときは何も出力しない。呼び出し側は元のテキストにフォールバックする。

set -euo pipefail

TEXT=$(cat)
LEN="${VV_SUMMARY_LEN:-200}"
[ -z "${OPENAI_API_KEY:-}" ] && exit 0
[ -z "$TEXT" ] && exit 0

PROMPT="次の文章を、音声で聞いて分かるように日本語${LEN}文字程度で要約してください。記号や箇条書きは使わず、地の文だけで書いてください。"

BODY=$(jq -n --arg m "gpt-4o-mini" --arg p "$PROMPT" --arg t "$TEXT" '{
  model: $m,
  messages: [
    { role: "system", content: $p },
    { role: "user", content: $t }
  ],
  temperature: 0.2
}')

curl -s -m 20 https://api.openai.com/v1/chat/completions \
  -H "Authorization: Bearer $OPENAI_API_KEY" \
  -H "Content-Type: application/json" \
  -d "$BODY" \
  | jq -r '.choices[0].message.content // empty'
