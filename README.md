# claude-voicevox

Claude Code の応答を [VOICEVOX](https://voicevox.hiroshiba.jp/) か [AivisSpeech](https://aivis-project.com/) で読み上げる CLI とフック。
**話速の調整**と、**複数ターミナルで同時に喋らないための読み上げキュー**を備えています。

ターミナルを注視していられないときに、Claude Code が何を返したかを耳で追うための道具です。

YouTubeの動画を別の声で聴くアプリ「声替え」も入っています。使い方は[Mac版](docs/app.md)と[iPhone版](docs/iphone.md)にあります。

```mermaid
flowchart LR
    A["Claude Code<br/>応答完了"] --> B["Stop フック<br/>voicevoice-hook.sh"]
    B --> C{"有効化フラグ<br/>~/.voicevoice_enabled"}
    C -->|なし| Z["即終了"]
    C -->|あり| D["フックの入力から<br/>最後の応答を取り出す"]
    D --> E["Markdown 除去<br/>コード・表・URL"]
    E --> F{"長文?"}
    F -->|要約フィルタあり| G["VV_SUMMARIZER"]
    F -->|なし| H["8 秒を目安に"]
    G --> I["vv"]
    H --> I
    I --> J["VOICEVOX / AivisSpeech<br/>audio_query → speedScale → synthesis"]
    J --> K{"他が読み上げ中?"}
    K -->|はい| L["順番待ち"]
    K -->|いいえ| M["afplay で再生"]
    L --> M
```

## できること

| 機能                     | 説明                                                                     |
| ------------------------ | ------------------------------------------------------------------------ |
| エンジンの選択           | VOICEVOX が起動していれば VOICEVOX、無ければ AivisSpeech。固定もできる    |
| 話速の調整               | 合成に渡す `speedScale` を直接指定する (0.5〜2.0)                        |
| 読み上げキュー           | 複数のターミナルから同時に呼ばれても、先着順に1つずつ読み上げる          |
| セッション単位の打ち切り | 同じセッションで新しい応答が来たら古い読み上げを止める。他の窓は止めない |
| 読み上げ用の整形         | コードブロック・表・URL・見出しなど、音声に向かない記法を落とす           |
| 要約フィルタの差し込み   | `VV_SUMMARIZER` に任意のコマンドを設定すると、読み上げ前に要約できる      |

## 必要なもの

- macOS (Apple Silicon で確認。`afplay` を使用)
- 次のどちらか一方。起動しておくこと
  - [VOICEVOX](https://voicevox.hiroshiba.jp/) — `127.0.0.1:50021` で待ち受ける
  - [AivisSpeech](https://aivis-project.com/) — `127.0.0.1:10101` で待ち受ける。VOICEVOX 互換の API を持つ
- `jq` (`brew install jq`)
- `curl` / `python3` / `perl` — macOS 標準で入っています
- [Claude Code](https://claude.com/claude-code) — 自動読み上げを使う場合のみ
- `yt-dlp` / `deno` (`brew install yt-dlp deno`) — `vv yt`を使う場合のみ

## インストール

```bash
git clone https://github.com/BoxPistols/claude-voicevox.git
cd claude-voicevox
./install.sh
```

インストーラは次を行います。

1. 依存コマンドと、VOICEVOX / AivisSpeech の疎通を確認する
2. `bin/vv` を `~/.local/bin/vv` に配置する
3. `hooks/voicevoice-hook.sh` を `~/.claude/hooks/` に配置する
4. `~/.claude/settings.json` の `Stop` フックに登録する (元の設定は`settings.json.bak-日時` の名前で退避)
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
vv -e aivis "こちらの声で"           # その回だけ AivisSpeech
vv engines                           # どちらが起動していて、どちらが使われるか
```

### コマンド一覧

| コマンド | 内容 |
| --- | --- |
| `vv "文"` | 文を読み上げる。ほかの読み上げが鳴っていれば順番を待つ |
| `echo "文" \| vv` | 標準入力から受け取った文を読み上げる |
| `vv` | 引数も標準入力も無ければヘルプを出す |
| `vv -l` | いま使われるエンジンの話者を「ID、名前（スタイル）」で出す。`vv -e aivis -l`でAivisSpeech |
| `vv engines` | 2つのエンジンの起動状態と、いま使われる方を出す |
| `vv on` | 自動読み上げをONにする（`~/.voicevoice_enabled`を作る） |
| `vv off` | 自動読み上げをOFFにする（`~/.voicevoice_enabled`を消す） |
| `vv status` | 自動読み上げがONかOFFかを出す |
| `vv cancel` | 再生中・待機中・合成中の読み上げをすべて止める |
| `vv cancel --tag ID` | 指定したセッションの読み上げだけを止める |
| `vv queue` | 順番待ちの一覧を出す |
| `vv yt URL` | YouTube動画の字幕を読み直す（[docs/youtube.md](docs/youtube.md)） |
| `vv iphone on` / `off` / `status` | iPhoneから送ったURLを音声にして返す（[docs/youtube.md](docs/youtube.md#iphoneで聴く)） |
| `vv voice A` | 動画を読む声を、保存したA・B・Cなどに切り替える（[保存のしかた](docs/youtube.md#声を保存して切り替える)） |
| `vv deepl` | 海外の動画を訳すDeepLのAPIキーを登録する |
| `vv config ytSpeaker ID` | `vv yt`で使う話者を変える（既定は126の里石ユカ） |
| `vv config show` | 今の設定を出す |
| `vv config engine 名前` | `auto`（既定）・`voicevox`・`aivis`のどれかに決める |
| `vv config speaker ID` | VOICEVOXの話者を固定する |
| `vv config aivisSpeaker ID` | AivisSpeechの話者を固定する。決めなければ最初の話者 |
| `vv config speed 値` | 話速を固定する（0.5〜2.0、1.0が標準） |
| `vv config host URL` | VOICEVOXの接続先を変える |
| `vv config aivisHost URL` | AivisSpeechの接続先を変える |
| `vv sec 秒` | 自動読み上げの長さの目安を変える。既定は8秒、`0`で秒数の制限なし |
| `vv config waitTimeout 秒` | 順番待ちの上限を変える |

### オプション一覧

その回の読み上げだけに効きます。固定したいときは`vv config`を使います。

| オプション | 内容 |
| --- | --- |
| `-e`, `--engine 名前` | `auto`・`voicevox`・`aivis` |
| `-s`, `--speaker ID` | 話者ID。IDはエンジンごとに別なので、指定した回は別のエンジンへ切り替えない |
| `--speed 値` | 話速（0.5〜2.0） |
| `-H`, `--host URL` | エンジンの接続先 |
| `-o`, `--out ファイル` | 再生せずWAVに書き出す。`vv cancel`の対象にならない |
| `--tag 名前` | セッションの識別子。`vv cancel --tag`で止める単位になる |
| `--no-queue` | 順番を待たずにすぐ再生する。ほかの読み上げと重なる |
| `-l`, `--list` | 話者一覧 |
| `-h`, `--help` | ヘルプ |

### 環境変数一覧

| 環境変数 | 既定値 | 使う場所 | 内容 |
| --- | --- | --- | --- |
| `VV_ENGINE` | `auto` | `vv` | 使うエンジン |
| `VV_SPEAKER` | 設定ファイルの値 | `vv` | VOICEVOXの話者ID |
| `VV_AIVIS_SPEAKER` | 最初の話者 | `vv` | AivisSpeechの話者ID |
| `VV_AIVIS_HOST` | `http://127.0.0.1:10101` | `vv` | AivisSpeechの接続先 |
| `VV_SPEED` | 設定ファイルの値 | `vv` | 話速 |
| `VV_HOST` | `http://127.0.0.1:50021` | `vv` | VOICEVOXの接続先 |
| `VV_MAXLEN` | `500` | フック | 自動読み上げで読む最大文字数。`vv sec`の秒数に関わらず先に効き、超えた分は「以下省略」になる |
| `VV_MAX_SECONDS` | `8` | `vv` | 自動読み上げの長さの目安（秒） |
| `VV_SUMMARIZER` | なし | フック | 長い応答を要約するコマンド（[読み上げ文字数と要約](#読み上げ文字数と要約)） |
| `VV_CONFIG` | `~/.config/voicevoice/config.json` | 両方 | 設定ファイルの場所 |
| `VV_STATE` | `~/.local/state/voicevoice` | `vv` | 順番待ちと取り消しの記録の置き場 |
| `VV_FLAG` | `~/.voicevoice_enabled` | 両方 | 自動読み上げのON/OFFを決めるファイル |

### よくある操作

| したいこと | 操作 |
| --- | --- |
| VOICEVOXの声を固定する | `vv -e voicevox -l`でIDを探し、`vv config speaker ID` |
| AivisSpeechの声を固定する | `vv -e aivis -l`でIDを探し、`vv config aivisSpeaker ID` |
| 少し速く喋らせる | `vv config speed 1.2` |
| 今の読み上げをすぐ止める | `vv cancel` |
| 止まらないときの最終手段 | `killall afplay`（`vv`以外の`afplay`の音も止まる） |
| しばらく黙らせる | `vv off`。戻すときは`vv on` |
| 音が出るか確かめる | `vv "テスト"` |
| 合成までできているか確かめる | `vv -o ~/Desktop/test.wav "テスト"`で書き出して再生する |

止める操作をよく使うなら、短い別名を登録しておくと打ち間違えません。
`vv cansel`のように綴りを間違えると、取り消しではなく「cansel」という文字列の読み上げになります。

```bash
echo "alias vs='vv cancel'" >> ~/.zshrc && source ~/.zshrc
```

### ほかのターミナルへの反映

設定はMacのユーザー単位で1か所にあるため、ターミナルごとの設定は要りません。

| 項目 | 場所 | 及ぶ範囲 |
| --- | --- | --- |
| 自動読み上げのON/OFF | `~/.voicevoice_enabled` | すべてのClaude Codeセッション |
| 声と話速 | `~/.config/voicevoice/config.json` | すべての`vv`の呼び出し |
| フックの登録 | `~/.claude/settings.json` | すべてのClaude Codeセッション |

- インストール前から開いていたClaude Codeのセッションにはフックが読み込まれていないことがあります。読み上げないときは再起動してください。
- 複数のターミナルで同時に応答が終わったときは、終わった順に1つずつ読み上げます。
- 同じセッションで次の応答が来たら、そのセッションの古い読み上げだけを止めます。ほかのターミナルの読み上げは止めません。
- VOICEVOXもAivisSpeechも起動していないと、自動読み上げはエラーを出さずに飛ばします。

### Claude Codeの`!`から使うとき

Claude Codeのプロンプトで`! vv cancel`のように打つと、Claude Codeの中でコマンドが動きます。
サンドボックスが有効な環境では、ほかのプロセスを止められず、エンジンにも接続できないまま、エラーを出さずに終わることがあります。
止まらないときは、Claude Codeの外のターミナルで実行してください。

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
優先順位は **コマンドライン引数 > 環境変数 (`VV_ENGINE` / `VV_SPEAKER` / `VV_SPEED` / `VV_HOST` など) > 設定ファイル > 既定値** です。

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

既定では8秒を目安に、文の終わりか読点までを読みます（`vv sec 15`のように変更できます）。切りのよい所で終わるため、およそ6〜10秒になります。返事が短ければ、その分だけ短く終わります。`vv sec 0`なら秒数の制限をなくします。

秒数の設定に関わらず、500文字を超えた分は先に切り、末尾に「以下省略」と付けます。長く読ませたいときは、秒数と一緒に`VV_MAXLEN`も大きくしてください。500文字を超える応答を要約してから読み上げたい場合は、フィルタコマンドを差し込めます。

```bash
export VV_SUMMARIZER="/path/to/claude-voicevox/examples/summarize-openai.sh"
export OPENAI_API_KEY="sk-..."
```

`VV_SUMMARIZER` は標準入力でテキストを受け取り、標準出力に要約を返すコマンドであれば何でも構いません。
参考実装は [`examples/summarize-openai.sh`](examples/summarize-openai.sh) にあります。

> 応答本文が外部サービスへ送信されます。業務で使う場合は送信先の可否を必ず確認してください。

## テスト

```bash
./test/run.sh
```

偽のエンジンを相手に動かすので、音は鳴らず、手元の設定にも触れません。

## ドキュメント

- [docs/setup.md](docs/setup.md) — ゼロから環境を作る手順
- [docs/app.md](docs/app.md) — YouTubeを別の声で聴くMacアプリ「声替え」
- [docs/iphone.md](docs/iphone.md) — 「声替え」のiPhone版
- [docs/youtube.md](docs/youtube.md) — YouTube動画を別の声で聴く（ターミナル）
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

## 音声の利用条件

自分の手元で聞くだけでなく、録った音声を公開するときは、使った声の規約を確かめてください。

- **VOICEVOX**: [VOICEVOX の利用規約](https://voicevox.hiroshiba.jp/term/)と各キャラクターの規約に従い、クレジットを表記する
- **AivisSpeech**: 音声モデルごとにライセンスが違う。配布ページで確かめる

## ライセンス

MIT License — [LICENSE](LICENSE) を参照してください。
