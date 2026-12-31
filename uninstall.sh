#!/bin/bash
# claude-voicevox アンインストーラ
#   --purge を付けると設定ファイルも削除する。

set -euo pipefail

BIN_DIR="${VV_BIN_DIR:-$HOME/.local/bin}"
HOOK_DIR="${VV_HOOK_DIR:-$HOME/.claude/hooks}"
SETTINGS="${VV_SETTINGS:-$HOME/.claude/settings.json}"
CONFIG="${VV_CONFIG:-$HOME/.config/voicevoice/config.json}"
STATE="${VV_STATE:-$HOME/.local/state/voicevoice}"
FLAG="${VV_FLAG:-$HOME/.voicevoice_enabled}"
CACHE="${VV_CACHE:-$HOME/.cache/voicevoice/yt}"

PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1

say() { printf '  %s\n' "$1"; }

echo "==> フックの解除"
HOOK_CMD="$HOOK_DIR/voicevoice-hook.sh"
if [ -f "$SETTINGS" ] && command -v jq >/dev/null 2>&1; then
  BAK=$(mktemp "$SETTINGS.bak-$(date +%Y%m%d-%H%M%S).XXXXXX")
  cp "$SETTINGS" "$BAK"
  jq --arg cmd "$HOOK_CMD" '
    if .hooks.Stop then
      .hooks.Stop = ([ .hooks.Stop[]
        | .hooks = [ .hooks[]? | select(.command != $cmd) ]
        | select((.hooks | length) > 0) ])
      | if (.hooks.Stop | length) == 0 then del(.hooks.Stop) else . end
    else . end
  ' "$BAK" > "$SETTINGS.tmp"
  mv "$SETTINGS.tmp" "$SETTINGS"
  say "settings.json から削除 (元の設定は $BAK)"
fi

if [ -f "${VV_AGENT_DIR:-$HOME/Library/LaunchAgents}/com.claude-voicevox.vv-yt.plist" ] && [ -x "$BIN_DIR/vv-yt" ]; then
  echo "==> iPhone連携の解除"
  "$BIN_DIR/vv-yt" iphone off || say "警告 常駐処理を解除できませんでした"
fi

echo "==> ファイルの削除"
for f in "$BIN_DIR/vv" "$BIN_DIR/vv-yt" "$HOOK_DIR/voicevoice-hook.sh"; do
  if [ -e "$f" ] || [ -L "$f" ]; then rm -f "$f"; say "削除 $f"; fi
done

if [ -d "$STATE" ]; then
  find "$STATE" -type f -delete 2>/dev/null || true
  rmdir "$STATE/queue" "$STATE" 2>/dev/null || true
  say "状態ディレクトリを整理 $STATE"
fi

if [ "$PURGE" = 1 ]; then
  [ -f "$CONFIG" ] && rm -f "$CONFIG" && say "削除 $CONFIG"
  [ -d "$CACHE" ] && rm -rf "$CACHE" && say "削除 vv yt の保存データ $CACHE"
  [ -f "$FLAG" ] && rm -f "$FLAG" && say "削除 有効化フラグ $FLAG"
else
  say "設定は残しました ($CONFIG)。消す場合は --purge を付けてください"
fi

echo "完了しました。"
