# claude-voicevox

Claude Code の応答を [VOICEVOX](https://voicevox.hiroshiba.jp/) で読み上げる CLI とフック。
**話速の調整**と、**複数ターミナルで同時に喋らないための読み上げキュー**を備えています。

ターミナルを注視していられないときに、Claude Code が何を返したかを耳で追うための道具です。

```mermaid
flowchart LR
    A["Claude Code<br/>応答完了"] --> B["Stop フック<br/>voicevoice-hook.sh"]
    B --> C{"有効化フラグ<br/>~/.voicevoice_enabled"}
    C -->|なし| Z["即終了"]
    C -->|あり| D["transcript から<br/>最後の応答を抽出"]
    D --> E["Markdown 除去<br/>コード・表・URL"]
    E --> F{"長文?"}
    F -->|要約フィルタあり| G["VV_SUMMARIZER"]
    F -->|なし| H["500 文字で打ち切り"]
    G --> I["vv"]
    H --> I
    I --> J["VOICEVOX<br/>audio_query → speedScale → synthesis"]
    J --> K{"他が読み上げ中?"}
    K -->|はい| L["順番待ち"]
    K -->|いいえ| M["afplay で再生"]
    L --> M
```

## できること

| 機能                     | 説明                                                                     |
| ------------------------ | ------------------------------------------------------------------------ |
| 話速の調整               | VOICEVOX の `speedScale` を直接指定する (0.5〜2.0)                        |
| 読み上げキュー           | 複数のターミナルから同時に呼ばれても、先着順に1つずつ読み上げる          |
| セッション単位の打ち切り | 同じセッションで新しい応答が来たら古い読み上げを止める。他の窓は止めない |
| 読み上げ用の整形         | コードブロック・表・URL・見出しなど、音声に向かない記法を落とす           |
| 要約フィルタの差し込み   | `VV_SUMMARIZER` に任意のコマンドを設定すると、読み上げ前に要約できる      |

## 必要なもの

- macOS (Apple Silicon で確認。`afplay` を使用)
- [VOICEVOX](https://voicevox.hiroshiba.jp/) — 起動してエンジンが `127.0.0.1:50021` で待ち受けていること
- `jq` (`brew install jq`)
- `curl` / `python3` / `perl` — macOS 標準で入っています
- [Claude Code](https://claude.com/claude-code) — 自動読み上げを使う場合のみ

## インストール

```bash
git clone https://github.com/BoxPistols/claude-voicevox.git
cd claude-voicevox
./install.sh
```

インストーラは次を行います。

1. 依存コマンドと VOICEVOX エンジンの疎通を確認する
2. `bin/vv` を `~/.local/bin/vv` に配置する
3. `hooks/voicevoice-hook.sh` を `~/.claude/hooks/` に配置する
4. `~/.claude/settings.json` の `Stop` フックに登録する (元の設定は `.bak` に退避)
5. `~/.config/voicevoice/config.json` を作成する (既存があれば維持)

何が起きるかだけ見たい場合は `./install.sh --dry-run`、
リポジトリを編集しながら使う場合は `./install.sh --link` でシンボリックリンクになります。

アンインストールは `./uninstall.sh`、設定ごと消すなら `./uninstall.sh --purge` です。

## 使い方

```bash
vv "こんにちは"                      # 読み上げる
echo "パイプからも読める" | vv
vv -s 3 --speed 1.5 "速く喋る"       # 話者と話速を一時的に変える
vv -o out.wav "ファイルに保存"       # 再生せず WAV を書き出す
vv -l                                # 話者一覧
```

### 自動読み上げの ON/OFF

```bash
vv on       # ON（~/.voicevoice_enabledを作る）
vv off      # OFF（~/.voicevoice_enabledを消す）
vv status   # 今の状態
```

`voicevoice` 本体 (下記の参照元) を入れている場合は `voicevoice on` / `voicevoice off` でも切り替えられます。
フラグファイルのパスは互換にしてあります。

### 設定

```bash
vv config show
vv config speaker 3        # 話者ID
vv config speed 1.3        # 話速 0.5-2.0
vv config host http://127.0.0.1:50021
vv config waitTimeout 180  # 順番待ちの上限 (秒)
```

設定は `~/.config/voicevoice/config.json` に保存されます。
優先順位は **コマンドライン引数 > 環境変数 (`VV_SPEAKER` / `VV_SPEED` / `VV_HOST`) > 設定ファイル > 既定値** です。

配置先を変えたい場合は、インストール時に次の環境変数を使えます。

| 環境変数       | 既定値                                | 用途                     |
| -------------- | ------------------------------------- | ------------------------ |
| `VV_BIN_DIR`   | `~/.local/bin`                        | `vv` の配置先            |
| `VV_HOOK_DIR`  | `~/.claude/hooks`                     | フックの配置先           |
| `VV_SETTINGS`  | `~/.claude/settings.json`             | 登録先の設定ファイル     |
| `VV_CONFIG`    | `~/.config/voicevoice/config.json`    | `vv` の設定ファイル      |
| `VV_STATE`     | `~/.local/state/voicevoice`           | キューとロックの置き場   |
| `VV_FLAG`      | `~/.voicevoice_enabled`               | 自動読み上げの有効化フラグ |

これらを揃えて渡せば、実環境に触れずに隔離した場所へ入れて試せます。

### キューの確認と取り消し

```bash
vv queue                   # 待機中の一覧
vv cancel                  # すべて取り消す
vv cancel --tag SESSION_ID # 特定セッションだけ取り消す
```

## 読み上げ文字数と要約

既定では 500 文字で打ち切ります (`VV_MAXLEN` で変更可)。
それを超える応答を要約してから読み上げたい場合は、フィルタコマンドを差し込めます。

```bash
export VV_SUMMARIZER="/path/to/claude-voicevox/examples/summarize-openai.sh"
export OPENAI_API_KEY="sk-..."
```

`VV_SUMMARIZER` は標準入力でテキストを受け取り、標準出力に要約を返すコマンドであれば何でも構いません。
参考実装は [`examples/summarize-openai.sh`](examples/summarize-openai.sh) にあります。

> 応答本文が外部サービスへ送信されます。業務で使う場合は送信先の可否を必ず確認してください。

## ドキュメント

- [docs/setup.md](docs/setup.md) — ゼロから環境を作る手順
- [docs/architecture.md](docs/architecture.md) — キューの設計と、なぜこの作りにしたか
- [docs/troubleshooting.md](docs/troubleshooting.md) — 音が出ないときの切り分け

## 参照元とクレジット

このリポジトリは [john-rocky/voicevoice](https://github.com/john-rocky/voicevoice) (MIT License) に着想を得た**独立実装**です。
フォークではなく、コードは書き起こしています。

参考にした点:

- Claude Code の `Stop` フックで応答を読み上げるという発想そのもの
- 有効化フラグ `~/.voicevoice_enabled` の有無で ON/OFF する方式 (パスを互換にしてあります)

本リポジトリで新たに実装した点:

- VOICEVOX の `audio_query` を書き換えて `speedScale` を制御する話速調整
- 複数プロセス間で読み上げを直列化するチケット方式のキュー
- セッションタグによる、同一セッションのみの打ち切り
- transcript から応答を取り出し、読み上げ向けに整形する処理
- 要約フィルタの差し込み口

音声は VOICEVOX により生成されます。生成した音声を公開する場合は、
[VOICEVOX の利用規約](https://voicevox.hiroshiba.jp/term/)および各キャラクターの規約に従い、
クレジット表記を行ってください。

## ライセンス

MIT License — [LICENSE](LICENSE) を参照してください。
