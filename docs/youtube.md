# YouTube動画を別の声で聴く (vv yt)

動画の字幕を台本にして、VOICEVOXの声で読み直します。元の音声は加工しません。
声質変換では元の抑揚と間が残るため、文から合成し直す方式にしています。

画面で操作したい場合は、アプリの声替え（[Mac版](app.md)、[iPhone版](iphone.md)）があります。

## 準備

```bash
brew install yt-dlp deno
./install.sh
```

`deno`は、`yt-dlp`がYouTubeを扱うために使います。

## 使い方

```bash
vv yt "https://www.youtube.com/watch?v=..."              # すぐ再生を始める
vv yt "https://www.youtube.com/watch?v=..." --check      # 合成が再生に追いつくかを測る
vv yt "https://www.youtube.com/watch?v=..." --script     # 台本だけを見る
vv yt "https://www.youtube.com/watch?v=..." --from 40    # 40文目から聴く
vv yt "https://www.youtube.com/watch?v=..." -o talk.m4a  # 1つのファイルに書き出す
vv yt talk.srt                                           # 手元の字幕や文章を読む
```

URLは引用符で囲みます。zshでは`?`がファイル名の検索に使われるためです。
声は里石ユカ (ID 126) が既定で、`vv`本体の話者とは別に`vv config ytSpeaker ID`で変えられます。
話速は`vv`の設定を使います。その回だけ変えるときは`-s`と`--speed`を付けます。
止めるときは`Ctrl-C`か`vv cancel`です。どちらも、続きから聴くための番号を表示します。

## 声を保存して切り替える

声、速さ、高さ、抑揚、間の組み合わせに、A・B・Cなどの名前を付けて残せます。

```bash
vv -e voicevox -l                                      # VOICEVOXの話者IDを調べる
vv -e aivis -l                                         # AivisSpeechの話者IDを調べる
vv voice A -s 13 --speed 1.4 --pitch -0.03             # Aに保存する
vv voice B -e aivis -s 888753763 --speed 1.3           # AivisSpeechの声をBに保存する
vv --voice A "この声で動画を読みます"                  # 短い文で試す
vv voice A                                             # 動画を読む声をAにする
vv yt "https://www.youtube.com/watch?v=..." --voice B  # その回だけBで聴く
```

`vv voice`で一覧を表示し、`vv voice A --speed 1.5`のように一部だけを直せます。`vv voice off`で、元の声に戻します。
最初に保存した声は、そのまま動画を読む声になります。`vv iphone`にも使います。アプリの声替えで保存した声とは別です。

| 調整 | 範囲 | VOICEVOX | AivisSpeech |
| --- | --- | --- | --- |
| `--speed` | 0.5〜2.0 | 速さ | 速さ |
| `--pitch` | -0.15〜0.15 | 声の高さ | 変えると音質が下がる。低い声の話者を選ぶほうがよい |
| `--intonation` | 0〜2 | 抑揚の大きさ | 感情の強さ。上げすぎると発声が崩れる。「ノーマル」の声では効かない |
| `--pause` | 0〜2 | 間の長さ | 文と文の間だけに効く |

AivisSpeechでの違いは、[AivisSpeech Engineの説明](https://github.com/Aivis-Project/AivisSpeech-Engine#voicevox-api-との互換性について)によります。

## 海外の動画を日本語で聴く

DeepLのAPIキーを登録すると、日本語字幕の無い動画を訳してから読みます。使い方は日本語の動画と同じです。

```bash
vv deepl
```

海外の動画を初めて聴く前に、1回だけ行います。キーは[DeepLのAPIキーの画面](https://www.deepl.com/your-account/keys)でコピーします。
「キー:」と出たら貼り付けて、Enterを押します。貼り付けても画面には何も表示されません。
使えるキーかどうかをDeepLに確かめてから登録します。登録し直すときも同じコマンドです。
消すときは`security delete-generic-password -s vv-deepl`を使います。

```bash
vv yt "https://www.youtube.com/watch?v=..." --script
vv yt "https://www.youtube.com/watch?v=..."
```

- キーはMacのキーチェーンに保存する。環境変数`DEEPL_AUTH_KEY`でも渡せるが、同じターミナルから動かすほかのプログラムにも見える。`vv iphone`では使えない
- 投稿者による日本語字幕があれば、訳さずにそれを使う
- 字幕を段落にまとめ、題名と直前の段落を文脈として渡す。話し言葉にする指示も付ける
- 訳文は保存し、同じ動画では2回目以降にDeepLを使わない
- キーが無い場合は、YouTubeの自動翻訳を使う
- 字幕の本文と動画の題名がDeepLに送られる

## iPhoneで聴く

iPhoneの共有メニューからURLを送ると、Macが音声を作り、iCloud Driveの`vv-yt`フォルダに置きます。

### Macの準備 (1回だけ)

```bash
vv iphone on
```

受け渡しフォルダを作り、60秒ごとの確認を始めます。
`vv iphone status`で状態と最近の記録を表示し、`vv iphone off`でやめます。作った音声は残ります。

iCloud Driveへのアクセスを求められたら許可します。
記録に「許可がありません」と出る場合は、表示されたプログラムをフルディスクアクセスに加えます。

### iPhoneの準備 (1回だけ)

「ショートカット」アプリで新しいショートカットを作ります。

1. 詳細 (i) で「共有シートに表示」をオンにし、受け取る種類を「URL」と「テキスト」にする
2. アクション「テキストファイルに追加」を加え、内容に「ショートカットの入力」を指定する
3. 保存先にiCloud Driveの`vv-yt`フォルダ、ファイルのパスに`inbox.txt`を指定する
4. 「新しい行にする」をオンにする

### 使い方

1. YouTubeの「共有」からショートカットを選ぶ
2. しばらくすると、「ファイル」アプリの`vv-yt`に`日付 題名 [動画のID].m4a`ができる
3. 圏外で聴く場合は、先にファイルを長押しして「ダウンロード」を選ぶ

作れなかった動画は、理由を書いた`失敗 動画ID.txt`を同じフォルダに置きます。
VOICEVOXが起動していなければMacが起動します。Macのスリープ中は進まず、復帰後に続けます。
`inbox.txt`にはURLがたまるので、不要になったら中身を消して構いません。

## 仕組み

1. `yt-dlp`で字幕だけを取得する。日本語の投稿者字幕、日本語の自動字幕、元言語の字幕 (DeepLで訳す)、YouTubeの自動翻訳の順に選ぶ
2. 字幕を文に区切る。句点が無い場合は、文末の形・無音の間・文字数で区切る
3. 1文ずつ合成し、できた文から再生する
4. 字幕と音声は`~/.cache/voicevoice/yt`に残し、2回目以降に使う (`VV_CACHE`で変更可)

再生は`vv`と同じ順番待ちを使い、1文ごとに順番を取り直します。
聴いている途中でClaude Codeの応答が来ると、文の切れ目で割り込んで読み上げ、その後に続きへ戻ります。

## 制限

- 字幕が1つも無い動画には対応していない
- 掛け合いの動画も1人の声で読む。字幕に話者の情報が無いため
- 自動字幕の誤字は、そのまま読む

## 利用上の注意

YouTubeの利用規約は、許可のないダウンロードと自動化された手段でのアクセスを制限しています。
著作権法上の私的使用にあたるかどうかとは別の問題です。
書き出した音声は個人で聴く範囲にとどめ、公開や共有はしないでください。
