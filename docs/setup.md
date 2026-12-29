# ゼロから環境を作る

macOS の素の状態から、Claude Code の応答が読み上げられるまでの手順です。

## 1. VOICEVOX か AivisSpeech を入れる

どちらか一方で動きます。両方入れて使い分けることもできます。

### VOICEVOX

[voicevox.hiroshiba.jp](https://voicevox.hiroshiba.jp/) からアプリを入れて起動します。
アプリを起動している間、ローカルに HTTP エンジンが立ちます。

```bash
curl -s http://127.0.0.1:50021/version
# "0.25.2" のようにバージョンが返れば OK
```

返らない場合は VOICEVOX アプリが起動していません。

### AivisSpeech

[aivis-project.com](https://aivis-project.com/) からアプリを入れて起動します。初回は音声モデルを取り込むので、数分かかることがあります。

```bash
curl -s http://127.0.0.1:10101/version
```

## 2. jq を入れる

```bash
brew install jq
```

`curl` `python3` `perl` `afplay` は macOS に標準で入っています。

## 3. このリポジトリを入れる

```bash
git clone https://github.com/BoxPistols/claude-voicevox.git
cd claude-voicevox
./install.sh
```

`~/.local/bin` が PATH に無いと警告が出ます。その場合はシェル設定に追加してください。

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

## 4. 話者と話速を決める

```bash
vv -e voicevox -l          # VOICEVOX の話者一覧
vv -s 3 "話者3番のテストです"
vv -s 3 --speed 1.5 "話速を上げたテストです"
```

気に入った組み合わせを既定値にします。

```bash
vv config speaker 3
vv config speed 1.3
```

AivisSpeech は話者IDが別なので、別に決めます。

```bash
vv -e aivis -l                     # AivisSpeech の話者一覧
vv -e aivis -s 888753760 "テスト"  # 一覧で確かめたID
vv config aivisSpeaker 888753760
```

どちらを使うかは `vv config engine auto|voicevox|aivis` で決めます。`auto` は VOICEVOX を先に試し、起動していなければ AivisSpeech を使います。

## 5. 自動読み上げを有効にする

```bash
vv on
```

Claude Code を起動して何か聞いてみてください。応答の完了時に読み上げが始まります。
止めたいときは `vv off` です。

## 6. 動作確認とデバッグ

フックは Claude Code から標準入力で JSON を受け取ります。手で再現できます。

```bash
TRANSCRIPT=~/.claude/projects/<プロジェクト>/<セッションID>.jsonl
printf '{"session_id":"test","transcript_path":"%s","hook_event_name":"Stop"}' "$TRANSCRIPT" \
  | bash ~/.claude/hooks/voicevoice-hook.sh
```

読み上げ対象のテキストだけ確認したい場合は、フックを使わず抽出部分だけ流します。

```bash
jq -rs '[.[]|select(.type=="assistant")
        |[.message.content[]?|select(.type=="text")|.text]|join("\n")
        |select(length>0)] | last' "$TRANSCRIPT"
```
