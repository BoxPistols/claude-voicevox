#!/bin/bash
# claude-voicevox インストーラ
#   vv コマンドと Claude Code の Stop フックを配置し、settings.json に登録する。
#   --link を付けるとコピーではなくシンボリックリンクを張る (開発用)。
#   --dry-run で実際には書き込まず、何をするかだけ表示する。

set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${VV_BIN_DIR:-$HOME/.local/bin}"
HOOK_DIR="${VV_HOOK_DIR:-$HOME/.claude/hooks}"
SETTINGS="${VV_SETTINGS:-$HOME/.claude/settings.json}"
CONFIG="${VV_CONFIG:-$HOME/.config/voicevoice/config.json}"
HOST="${VV_HOST:-http://127.0.0.1:50021}"

MODE=copy
DRY=0
for a in "$@"; do
  case "$a" in
    --link) MODE=link ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) echo "不明なオプション: $a" >&2; exit 1 ;;
  esac
done

say() { printf '  %s\n' "$1"; }
run() { if [ "$DRY" = 1 ]; then say "[dry-run] $*"; else "$@"; fi; }

echo "==> 依存の確認"
MISSING=""
for c in jq curl python3 afplay perl; do
  if command -v "$c" >/dev/null 2>&1; then
    say "OK   $c"
  else
    say "不足 $c"
    MISSING="$MISSING $c"
  fi
done
if [ -n "$MISSING" ]; then
  echo "Error: 次のコマンドが必要です:$MISSING" >&2
  echo "       jq は 'brew install jq' で導入できます。" >&2
  exit 1
fi

if command -v yt-dlp >/dev/null 2>&1; then
  say "OK   yt-dlp"
else
  say "任意 yt-dlp がありません。vv yt を使う場合は 'brew install yt-dlp deno'"
fi

AIVIS_HOST="${VV_AIVIS_HOST:-http://127.0.0.1:10101}"
FOUND=0
if curl -s -f -m 2 "$HOST/version" >/dev/null 2>&1; then say "OK   VOICEVOX ($HOST) 応答あり"; FOUND=1; fi
if curl -s -f -m 2 "$AIVIS_HOST/version" >/dev/null 2>&1; then say "OK   AivisSpeech ($AIVIS_HOST) 応答あり"; FOUND=1; fi
if [ "$FOUND" = 0 ]; then
  say "警告 VOICEVOX にも AivisSpeech にも接続できません"
  say "     どちらかのアプリを起動してから使ってください"
fi

echo "==> vv コマンドの配置"
run mkdir -p "$BIN_DIR"
if [ "$MODE" = link ]; then
  run ln -sf "$SRC/bin/vv" "$BIN_DIR/vv"
  run ln -sf "$SRC/bin/vv-yt" "$BIN_DIR/vv-yt"
  say "リンク $BIN_DIR/vv -> $SRC/bin/vv"
else
  run cp "$SRC/bin/vv" "$BIN_DIR/vv"
  run cp "$SRC/bin/vv-yt" "$BIN_DIR/vv-yt"
  run chmod +x "$BIN_DIR/vv" "$BIN_DIR/vv-yt"
  say "コピー $BIN_DIR/vv"
fi

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) say "警告 $BIN_DIR が PATH にありません。シェル設定に次を追加してください:"
     say "     export PATH=\"$BIN_DIR:\$PATH\"" ;;
esac

echo "==> Claude Code フックの配置"
run mkdir -p "$HOOK_DIR"
if [ -f "$HOOK_DIR/voicevoice-hook.sh" ] && [ "$MODE" != link ]; then
  run cp "$HOOK_DIR/voicevoice-hook.sh" "$HOOK_DIR/voicevoice-hook.sh.bak"
  say "既存フックを .bak に退避"
fi
if [ "$MODE" = link ]; then
  run ln -sf "$SRC/hooks/voicevoice-hook.sh" "$HOOK_DIR/voicevoice-hook.sh"
  say "注意 リンク時はパスを埋め込めません。vv は PATH から解決されます"
elif [ "$DRY" = 1 ]; then
  say "[dry-run] hooks/voicevoice-hook.sh のパスを $BIN_DIR/vv に置換して配置"
else
  # vv の実際の配置先をフックへ埋め込む (BIN_DIR を変えても解決できるようにする)
  sed "s|__VV_PATH__|$BIN_DIR/vv|g" "$SRC/hooks/voicevoice-hook.sh" > "$HOOK_DIR/voicevoice-hook.sh"
  chmod +x "$HOOK_DIR/voicevoice-hook.sh"
fi
say "配置 $HOOK_DIR/voicevoice-hook.sh"

echo "==> settings.json への登録"
HOOK_CMD="$HOOK_DIR/voicevoice-hook.sh"
run mkdir -p "$(dirname "$SETTINGS")"
[ -f "$SETTINGS" ] || run bash -c "echo '{}' > '$SETTINGS'"
if [ "$DRY" = 1 ]; then
  say "[dry-run] Stop フックに $HOOK_CMD を登録"
else
  # 前からある控えを上書きしないよう、日時を付けて残す
  BAK=$(mktemp "$SETTINGS.bak-$(date +%Y%m%d-%H%M%S).XXXXXX")
  cp "$SETTINGS" "$BAK"
  jq --arg cmd "$HOOK_CMD" '
    .hooks = (.hooks // {})
    | .hooks.Stop = (.hooks.Stop // [])
    | if any(.hooks.Stop[]?.hooks[]?; .command == $cmd)
      then .
      else .hooks.Stop += [{
        matcher: "",
        hooks: [{ type: "command", command: $cmd, timeout: 10 }]
      }]
      end
  ' "$BAK" > "$SETTINGS.tmp"
  mv "$SETTINGS.tmp" "$SETTINGS"
  say "登録 Stop -> $HOOK_CMD (元の設定は $BAK)"
  if jq -e --arg cmd "$HOOK_CMD" 'any(.hooks.Stop[]?.hooks[]?; (.command // "") | . != $cmd and test("speak-reply"))' "$SETTINGS" >/dev/null; then
    say "警告 別の読み上げ (speak-reply.mjs) も Stop フックに登録されています。応答が二重に読まれます"
    say "     どちらか一方を settings.json から外してください"
  fi
fi

echo "==> 設定ファイル"
if [ -f "$CONFIG" ]; then
  say "既存の設定を維持: $CONFIG"
else
  run mkdir -p "$(dirname "$CONFIG")"
  run cp "$SRC/config/config.example.json" "$CONFIG"
  say "作成 $CONFIG"
fi

cat <<'DONE'

インストールが完了しました。

  vv "こんにちは"          動作確認
  vv -l                    話者一覧
  vv engines               VOICEVOX / AivisSpeech の起動状態
  vv config engine aivis   AivisSpeech を使う (既定は auto)
  vv config speaker 3      話者を変更
  vv config speed 1.3      話速を変更
  vv on                    Claude Code の自動読み上げを有効化
  vv off                   無効化
DONE
