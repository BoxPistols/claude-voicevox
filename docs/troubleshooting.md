# 困ったときに

## 音が出ない

上から順に切り分けます。

### 1. VOICEVOX エンジンは動いているか

```bash
curl -s http://127.0.0.1:50021/version
```

無反応なら VOICEVOX アプリを起動します。`vv engines` なら、AivisSpeech も含めてまとめて確かめられます。

### 2. vv 単体で鳴るか

```bash
vv "テストです"
```

鳴らない場合はエラーメッセージが出ているはずです。
`Error: VOICEVOX に接続できません` ならエンジン側、
何も出ずに無音ならシステムの音量や出力先を確認します。

### 3. 有効化フラグはあるか

```bash
ls -l ~/.voicevoice_enabled
```

無ければ `vv on` で作ります。

### 4. フックは登録されているか

```bash
jq '.hooks.Stop' ~/.claude/settings.json
```

`voicevoice-hook.sh` のフルパスが入っているか確認します。
入っていなければ `./install.sh` をやり直します。

### 5. フックを手で叩いてみる

```bash
TRANSCRIPT=$(ls -t ~/.claude/projects/*/*.jsonl | head -1)
printf '{"session_id":"test","transcript_path":"%s"}' "$TRANSCRIPT" \
  | bash ~/.claude/hooks/voicevoice-hook.sh
echo "exit=$?"
```

### よくある原因: バイナリの探索パス

フックはコマンドをフルパスで探します。
`~/.local/bin` に `vv` が無い、あるいは別の場所に入れた場合は無音のまま終了します。
`command -v vv` で実体の場所を確認してください。

## 同じ応答が2回読まれる

別の読み上げも Stop フックに登録されています。

```bash
jq -r '.hooks.Stop[].hooks[].command' ~/.claude/settings.json
```

`voicevoice-hook.sh` のほかに `speak-reply.mjs` などがあれば、どちらか一方を外します。

## 喋り出すのが遅い

読み上げが他のターミナルの分を待っている可能性があります。

```bash
vv queue
```

待機中の一覧が出ます。全部止めるなら `vv cancel` です。

## 前の読み上げが止まらない

```bash
vv cancel          # すべて取り消す
pkill afplay       # それでも残る場合の最終手段
```

## 話速が変わらない

`vv config show` で現在値を確認します。
コマンドライン引数と環境変数が設定ファイルより優先されるため、
`VV_SPEED` が設定されたままになっていないか確認してください。

```bash
echo "$VV_SPEED"
```

## キューが詰まって動かない

異常終了でロックが残ることがあります。通常は次回実行時に自動で掃除されますが、
手で消す場合は次のとおりです。

```bash
find ~/.local/state/voicevoice/queue -type f -delete
rm -rf ~/.local/state/voicevoice/speak.lock
```

## 読み上げ内容がおかしい

抽出されたテキストを確認します。

```bash
TRANSCRIPT=$(ls -t ~/.claude/projects/*/*.jsonl | head -1)
jq -rs '[.[]|select(.type=="assistant")
        |[.message.content[]?|select(.type=="text")|.text]|join("\n")
        |select(length>0)] | last' "$TRANSCRIPT"
```
