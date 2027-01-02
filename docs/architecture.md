# 設計メモ

## なぜ VOICEVOX の API を直接叩くのか

話速を変えるためです。VOICEVOX の合成は 2 段階になっています。

1. `POST /audio_query?text=...&speaker=N` — 読み・アクセント・話速などを含む JSON を返す
2. `POST /synthesis?speaker=N` — その JSON を渡すと WAV が返る

話速は 1 で返る JSON の `speedScale` に入っています。
つまり **1 と 2 の間で JSON を書き換える**必要があり、
合成をひとつのコマンドに閉じている CLI ラッパー越しでは触れません。

`vv` は次のようにしています。

```bash
curl -s -X POST "$HOST/audio_query?text=...&speaker=$SPEAKER" -o query.json
jq --argjson sp "$SPEED" '.speedScale=$sp' query.json > query2.json
curl -s -X POST "$HOST/synthesis?speaker=$SPEAKER" -d @query2.json -o out.wav
afplay out.wav
```

`audio_query` は POST ですが、パラメータはクエリ文字列で渡します。
本文ではないので `--data-urlencode` をそのまま使えません。
`curl -G` で URL エンコードだけ行い、その URL に POST しています。

```bash
URL=$(curl -s -o /dev/null -w '%{url_effective}' -G \
  --data-urlencode "text=$TEXT" --data-urlencode "speaker=$SPEAKER" \
  "$HOST/audio_query")
curl -s -X POST "$URL" -o query.json
```

## エンジンの切り替え

AivisSpeech のエンジンは VOICEVOX ENGINE を土台にしていて、`/version` `/speakers` `/audio_query` `/synthesis` を同じ形で呼べます。
違うのは接続先のポートと話者IDです。そのため `vv` は、最初に接続先と話者IDだけを決め、あとは同じ処理を通します。

- 話者IDはエンジンごとに別なので、設定も `speaker` と `aivisSpeaker` に分けています
- `-s` で話者を指定した回は、別のエンジンへ切り替えません。同じ番号が別の声を指すか、存在しないためです
- AivisSpeech の話者を決めていなければ、歌唱用を除いた最初のスタイルを使います

## 読み上げキュー

ターミナルを複数開いて Claude Code を並行して走らせると、
応答の完了が重なって同時に喋り出し、どちらも聞き取れなくなります。
これを避けるため、**再生だけ**をプロセス間で直列化します。

### チケット方式

```
~/.local/state/voicevoice/
├── queue/
│   ├── 0001787571390199-77427   ← 「ミリ秒-PID」。中身は "PID タグ"
│   └── 0001787571390945-77465
└── speak.lock/                  ← ディレクトリ。mkdir の原子性を排他に使う
    └── pid
```

1. 合成が終わったらチケットを置く
2. 自分のチケットがキュー内で最も古く、かつ `mkdir speak.lock` に成功したら再生する
3. 再生が終わったらロックとチケットを消す

チケット名を「ミリ秒-PID」にしてあるので、辞書順がそのまま到着順になります。

### 合成はキューの前、再生はキューの後

チケットを置くのは **合成が終わった後**です。
先にチケットを取ってしまうと、先頭のプロセスが合成している間、
後続が待たされます (head-of-line blocking)。
合成は並行させ、再生だけを直列にするのが目的なので、この順序にしています。

### 死んだプロセスの掃除

チケットには PID を書いてあり、`kill -0` で生存確認します。
反応がなければチケットを消します。ロックも同様に `pid` ファイルで判定します。
これがないと、途中で `Ctrl-C` されたプロセスのロックが残って全体が止まります。

### セッションタグ

`--tag` にセッション ID を渡します。フックは読み上げの前に
`vv cancel --tag <セッションID>` を呼び、**同じセッションの**古い読み上げだけを止めます。

- 同じ窓で続けて応答が返った → 古い読み上げは用済みなので打ち切る
- 別の窓の読み上げ → 止めずに待つ

グローバルに `pkill afplay` してしまうと後者まで殺してしまうため、タグで区別しています。

### 合成中の取り消し

チケットは合成が終わってから置くので、`vv cancel`を呼んだ時点で合成中のプロセスはキューに見えません。
そのため`vv cancel`は実行した時刻を`cancel-all`（タグ指定なら`cancel-tag-<タグ>`）に書き残します。
各`vv`は自分の起動時刻を覚えておき、合成の後・順番待ちの間・再生の直前にこの記録と比べ、
起動より後に取り消されていれば鳴らさずに終了します。
エンジンがCPUで動いていると数文の合成に数十秒かかるため、この取りこぼしは実際に起きます。

## フックが受け取るもの

Claude Code の `Stop` フックは標準入力で JSON を受け取ります。

```json
{
  "session_id": "...",
  "transcript_path": "/Users/…/.claude/projects/<project>/<session>.jsonl",
  "cwd": "...",
  "hook_event_name": "Stop",
  "stop_hook_active": false,
  "last_assistant_message": "..."
}
```

新しい版の Claude Code は、最終応答の本文を `last_assistant_message` に入れて渡します。あればそれを使います。

無い版では、`transcript_path` の JSONL から取り出します。1 行が 1 イベントで、`type == "assistant"` の
`message.content[]` から `type == "text"` を拾って連結し、その最後のものが最終応答です。

`content` が `tool_use` や `thinking` だけの行もあるため、
テキストが空の行を除いてから最後を取る必要があります。

## 読み上げ用の整形

そのまま渡すとコードや記号を延々と読み上げてしまうので、perl で落としています。

| 対象               | 処理             |
| ------------------ | ---------------- |
| コードブロック     | 丸ごと削除       |
| インラインコード   | バッククォート除去 |
| リンク・画像       | ラベルだけ残す   |
| 生 URL             | 「リンク」に置換 |
| 見出し `#`         | 記号を削除       |
| 箇条書き `-`       | 読点に置換       |
| 表 `\| … \|`       | 行ごと削除       |

## 拡張点

長い応答は、既定で8秒を目安に、文の終わりか読点までを読みます。長さは`audio_query`が返す音の長さから求めます。
`VV_SUMMARIZER` に「標準入力を受けて標準出力に返す」コマンドを設定すると、
打ち切りの代わりに要約を挟めます。失敗時は何も出力させず、元のテキストに戻します。
