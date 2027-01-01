import Foundation

/// 台本の中の位置。何番目の段落の、何文目か。
public struct LineID: Hashable, Comparable, Sendable {
    public var passage: Int
    public var index: Int
    public init(_ passage: Int, _ index: Int) {
        self.passage = passage
        self.index = index
    }
    public static func < (a: LineID, b: LineID) -> Bool { (a.passage, a.index) < (b.passage, b.index) }
}

/// 続けて読み上げる1文。
public struct Line: Identifiable, Equatable, Sendable {
    public var id: LineID
    public var text: String
    /// 動画の中で話されている範囲 (秒)
    public var start: Double
    public var end: Double
    public init(id: LineID, text: String, start: Double, end: Double) {
        self.id = id
        self.text = text
        self.start = start
        self.end = end
    }
}

/// 話のまとまり。訳すときの単位で、日本語の字幕では1文が1段落になる。
public struct Passage: Identifiable, Equatable, Sendable {
    public var id: Int
    public var start: Double
    public var end: Double
    /// 訳す前の文章。日本語の字幕ではnil
    public var source: String?
    /// 読み上げる文。まだ訳していなければnil
    public var lines: [Line]?
}

// MARK: - 字幕の手入れ

private let speakers = "ずんだもん|四国めたん|めたん|春日部つむぎ|つむぎ|青山龍星|九州そら|東北きりたん|きりたん|ゆっくり霊夢|ゆっくり魔理沙|霊夢|魔理沙"
/// 角括弧の注記と、話者が替わる印の「>>」。items[0]、[1, 2]、x >> 1 のようなコードは残す
private let noise = regex(#"[\[（(](?:音楽|拍手|笑い?|BGM|効果音|music|applause|laughter)[\]）)]|(?<![a-z0-9_)\]])\[(?![0-9 ,.:-]*[0-9a-z]?\])[^\]]{1,16}\]|[♪♫]+|(?m:^)\s*>>+|(?<!>)>>+(?!>| ?[0-9])"#, [.caseInsensitive])
private let label = regex("^\\s*(?:(?:\(speakers))\\s*[：:]|[（(【](?:\(speakers))[)）】])\\s*")
private let link = regex(#"https?://[^\s、。）)」]+"#)
private let japaneseBreak = regex(#"(?<=[^\x00-\x7F])[ \t]*[\r\n]+[ \t]*(?=[^\x00-\x7F])"#)
private let spaces = regex(#"\s+"#)
private let invisible = regex(#"[\x{200B}-\x{200F}\x{FEFF}]"#)
private let hasWord = regex(#"[\p{L}\p{N}]"#)

/// 音楽などの注記、話者名、URLを取り除く。
func clean(_ cue: Cue) -> TimedText {
    var text = TimedText(cue.words)
    text.replace(invisible, with: "")
    text.replace(noise, with: "")
    text.replace(label, with: "")
    text.replace(link, with: "リンク")
    text.replace(japaneseBreak, with: "")
    text.replace(spaces, with: " ")
    return text.trimmed()
}

// MARK: - 日本語の字幕 → 文

/// これ以上あいたら文の切れ目とみなす (秒)
private let gap = 0.8
/// 句点が無いとき、この文字数を超えたら字幕の切れ目で区切る
private let softLimit = 60
/// 1文の上限
private let hardLimit = 120

private let punctuation = regex(#"[。！？!?]+[」』）)]*(?![。！？!?」』）)])|[a-z]\.(?=\s)"#)
private let sentenceEnd = regex(
    "(?:です|ます|ました|でした|ません|ましょう|でしょう|ください|(?:な|る|た|い)のだ|"
    + "(?:です|ます|だ|のだ|した|でしょ)(?:よね|[ねよ])|ですか|ますか|のか|んだ|だった|である)$")
/// 「です」の後にこれが続くなら、文はまだ終わっていない
private let continuation = regex(
    "^(?:けれど|けど|けれども|が(?!ん)|から|ので|のに|し(?![かっまたてばんょゅゃ])|ね|よ(?![くっりうろ])|"
    + "か(?![なつらくけ])|って|と(?!いうわけ|いうこと|ても|りあ|ころ|き))")

public func japaneseScript(from cues: [Cue]) -> [Passage] {
    var result: [TimedText] = [], buffer = TimedText(), previousEnd: Double?

    func flush() {
        var rest = buffer
        buffer = TimedText()
        while rest.count > hardLimit {
            let units = rest.units
            // 読点か空白で切る。無ければ上限で切る
            let cut = (20..<hardLimit).last { [0x3001, 44, 32].contains(units[$0]) }.map { $0 + 1 } ?? safeCut(units, hardLimit)
            result.append(rest.cut(cut).trimmed())
        }
        result.append(rest.trimmed())
    }

    for cue in cues {
        let text = clean(cue)
        guard !text.isEmpty else { continue }
        if !buffer.isEmpty {
            let pause = text.start - (previousEnd ?? text.start)
            if pause >= gap || (sentenceEnd.matches(buffer.text) && !continuation.matches(text.text))
                || buffer.count > softLimit { flush() }
        }
        buffer.join(text)
        while let match = punctuation.firstMatch(in: buffer.text, range: NSRange(location: 0, length: buffer.count)),
              match.range.upperBound < buffer.count {
            var rest = buffer
            buffer = rest.cut(match.range.upperBound)
            flush()
            buffer = rest.trimmed()
        }
        if let last = buffer.units.last, [0x3002, 0xFF01, 0xFF1F].contains(last) { flush() }
        previousEnd = text.end
    }
    flush()
    return result.filter { hasWord.matches($0.text) }.enumerated().map { i, text in
        Passage(id: i, start: text.start, end: text.end, source: nil,
                lines: [Line(id: LineID(i, 0), text: text.text, start: text.start, end: text.end)])
    }
}

/// 絵文字などの途中で切らない位置に直す。
private func safeCut(_ units: [UInt16], _ n: Int) -> Int {
    n < units.count && UTF16.isTrailSurrogate(units[n]) ? n - 1 : n
}

// MARK: - 日本語以外の字幕 → 訳す段落

/// 映像と声がずれすぎないよう、15〜30秒ほどの長さにまとめる。前後の段落は、訳すときに文脈として渡す。
public func foreignScript(from cues: [Cue]) -> [Passage] {
    var result: [TimedText] = [], buffer = TimedText(), previousEnd: Double?
    for cue in cues {
        var text = clean(cue)
        while !text.isEmpty {
            // 1つの字幕に複数の文が入っていれば、文ごとに見る
            let match = foreignEnd.firstMatch(in: text.text, range: NSRange(location: 0, length: text.count))
            let piece = text.cut(match?.range.upperBound ?? text.count).trimmed()
            text = text.trimmed()
            guard !piece.isEmpty else { continue }
            if !buffer.isEmpty {
                let size = weight(buffer), pause = piece.start - (previousEnd ?? piece.start)
                let ended = foreignEnd.matches(buffer.text + " ")
                if (ended && size > 240) || (pause >= 0.6 && size > 160) || pause >= 3 || size > 520 {
                    result.append(buffer)
                    buffer = TimedText()
                }
            }
            buffer.join(piece)
            previousEnd = piece.end
        }
    }
    result.append(buffer)
    return result.filter { hasWord.matches($0.text) }.enumerated().map { i, text in
        Passage(id: i, start: text.start, end: text.end, source: text.text, lines: nil)
    }
}

private let foreignEnd = regex(#"[.!?。！？]+["'”’)]*(?=\s|$)|[。！？]+[」』）]*"#)

/// 英字の文章に換算した長さ。漢字やハングルは1文字の情報量が多い。
private func weight(_ text: TimedText) -> Int {
    text.units.reduce(0) { $0 + ($1 >= 0x2E80 ? 3 : 1) }
}

/// 訳文を文に区切り、段落の時間を文字数で割り当てる。
public func lines(ofTranslation text: String, in passage: Passage) -> [Line] {
    let script = japaneseScript(from: [Cue(text.trimmingCharacters(in: .whitespacesAndNewlines), passage.start, passage.end)])
    return script.compactMap(\.lines).flatMap { $0 }.enumerated().map { i, line in
        Line(id: LineID(passage.id, i), text: line.text, start: line.start, end: line.end)
    }
}
