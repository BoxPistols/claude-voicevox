import DubKit
import Foundation

/// 声のデータの1ファイル。何人分かの声が入っている。
public struct VoicePack: Identifiable, Sendable {
    public let id: Int
    public let bytes: Int
    public let voices: [Voice]

    public static let all = catalogue.split(separator: "\n").compactMap { VoicePack(row: String($0)) }
    public static let voices = all.flatMap(\.voices)

    /// 声が入っているファイル
    public static func containing(_ voice: Voice) -> VoicePack? { home[voice.id] }
    private static let home = Dictionary(uniqueKeysWithValues: all.flatMap { pack in pack.voices.map { ($0.id, pack) } })

    private init?(row: String) {
        let parts = row.split(separator: "|"), numbers = parts[0].split(separator: " ").compactMap { Int($0) }
        guard numbers.count == 2 else { return nil }
        id = numbers[0]
        bytes = numbers[1]
        voices = parts.dropFirst().flatMap { person -> [Voice] in
            let name = person.prefix { $0 != ":" }
            return person.dropFirst(name.count + 2).split(separator: " ").compactMap { style in
                let pair = style.split(separator: "=")
                return Int(pair[1]).map { Voice(engine: .voicevox, styleID: $0, speaker: String(name), style: String(pair[0])) }
            }
        }
    }

    // MARK: 置き場所

    public static let terms = URL(string: "https://github.com/VOICEVOX/voicevox_vvm/blob/\(version)/TERMS.txt")!
    var source: URL { URL(string: "https://raw.githubusercontent.com/VOICEVOX/voicevox_vvm/\(version)/vvms/\(id).vvm")! }
    func file(in folder: URL) -> URL { folder.appendingPathComponent("\(version)-\(id).vvm") }
    func isStored(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: file(in: folder).path) }
}

private let version = "0.18.0"

/// voicevox_vvm 0.18.0に入っている、読み上げに使える声。ファイルの番号と大きさ、話者ごとの話し方とスタイルID。
private let catalogue = """
    0 59308488|四国めたん: ノーマル=2 あまあま=0 ツンツン=6 セクシー=4|ずんだもん: ノーマル=3 あまあま=1 ツンツン=7 セクシー=5|春日部つむぎ: ノーマル=8|雨晴はう: ノーマル=10
    1 60571189|冥鳴ひまり: ノーマル=14
    2 59308683|九州そら: ノーマル=16 あまあま=15 ツンツン=18 セクシー=17
    3 63346737|波音リツ: ノーマル=9 クイーン=65|中国うさぎ: ノーマル=61 おどろき=62 こわがり=63 へろへろ=64
    4 59304904|玄野武宏: ノーマル=11|剣崎雌雄: ノーマル=21
    5 57611312|四国めたん: ささやき=36 ヒソヒソ=37|ずんだもん: ささやき=22 ヒソヒソ=38|九州そら: ささやき=19
    6 59304854|No.7: ノーマル=29 アナウンス=30 読み聞かせ=31
    7 58326212|後鬼: 人間ver.=27 ぬいぐるみver.=28
    8 59304782|WhiteCUL: ノーマル=23 たのしい=24 かなしい=25 びえーん=26
    9 58328935|白上虎太郎: ふつう=12 わーい=32 びくびく=33 おこ=34 びえーん=35
    10 58327087|玄野武宏: 喜び=39 ツンギレ=40 悲しみ=41|ちび式じい: ノーマル=42
    11 61687324|櫻歌ミコ: ノーマル=43 第二形態=44 ロリ=45|ナースロボ＿タイプＴ: ノーマル=47 楽々=48 恐怖=49 内緒話=50
    12 59305189|†聖騎士 紅桜†: ノーマル=51|雀松朱司: ノーマル=52|麒ヶ島宗麟: ノーマル=53
    13 61686018|春歌ナナ: ノーマル=54|猫使アル: ノーマル=55 おちつき=56 うきうき=57|猫使ビィ: ノーマル=58 おちつき=59 人見知り=60
    14 66281498|栗田まろん: ノーマル=67|あいえるたん: ノーマル=68|満別花丸: ノーマル=69 元気=70 ささやき=71 ぶりっ子=72 ボーイ=73|琴詠ニア: ノーマル=74
    15 67265793|ずんだもん: ヘロヘロ=75 なみだめ=76|青山龍星: ノーマル=13 熱血=81 不機嫌=82 喜び=83 しっとり=84 かなしみ=85 囁き=86|もち子さん: ノーマル=20 セクシー／あん子=66 泣き=77 怒り=78 喜び=79 のんびり=80|小夜/SAYO: ノーマル=46
    16 59303880|後鬼: 人間（怒り）ver.=87 鬼ver.=88
    17 59304258|Voidoll: ノーマル=89
    18 62519486|ぞん子: ノーマル=90 低血圧=91 覚醒=92 実況風=93|中部つるぎ: ノーマル=94 怒り=95 ヒソヒソ=96 おどおど=97 絶望と敗北=98
    19 60021787|離途: ノーマル=99 シリアス=101|黒沢冴白: ノーマル=100
    20 60535324|ユーレイちゃん: ノーマル=102 甘々=103 哀しみ=104 ささやき=105 ツクモちゃん=106
    21 63195138|猫使アル: つよつよ=110 へろへろ=111|猫使ビィ: つよつよ=112|東北ずん子: ノーマル=107|東北きりたん: ノーマル=108|東北イタコ: ノーマル=109
    22 63409684|あんこもん: ノーマル=113 つよつよ=114 よわよわ=115 けだるげ=116
    23 60022581|あんこもん: ささやき=117
    24 60024319|夜語トバリ: ノーマル=118 明るい=119 哀しみ=120 呆れ=121|暁記ミタマ: ノーマル=122 怒り=123 哀しみ=124 ささやき=125|里石ユカ: つぼみ=126
    25 60022590|ブイブイ・コバコ: ノーマル=127
    """
