import Foundation

private let word = try! NSRegularExpression(pattern: "[A-Za-z]+")
private let gapBetweenWords = try! NSRegularExpression(pattern: "(?<=[A-Za-z]) +(?=[A-Za-z])")

private func ranges(of pattern: NSRegularExpression, in text: String) -> [Range<String.Index>] {
    pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
}

/// 文の中の英単語。
public func englishWords(in text: String) -> [String] { ranges(of: word, in: text).map { String(text[$0]) } }

/// 英単語の間の空白で、文を分ける。
///
/// 分けずに読みを調べると、空白のところで間 (ま) があく。別々に調べてからつなぐと、続けて読める。
public func splitBetweenEnglishWords(_ text: String) -> [String] {
    var parts: [String] = [], start = text.startIndex
    for gap in ranges(of: gapBetweenWords, in: text) {
        parts.append(String(text[start..<gap.lowerBound]))
        start = gap.upperBound
    }
    return parts + [String(text[start...])]
}

/// 辞書に無い英単語は、VOICEVOX COREが1文字ずつ読む。そのときの読み。「ー」は、前の音の母音で表される。
public func spelledOut(_ word: String) -> String { word.uppercased().compactMap { letters[$0]?.stretched }.joined() }

private let letters: [Character: (name: String, stretched: String)] = [
    "A": ("エー", "エエ"), "B": ("ビー", "ビイ"), "C": ("シー", "シイ"), "D": ("ディー", "ディイ"), "E": ("イー", "イイ"),
    "F": ("エフ", "エフ"), "G": ("ジー", "ジイ"), "H": ("エイチ", "エイチ"), "I": ("アイ", "アイ"), "J": ("ジェー", "ジェエ"),
    "K": ("ケー", "ケエ"), "L": ("エル", "エル"), "M": ("エム", "エム"), "N": ("エヌ", "エヌ"), "O": ("オー", "オオ"),
    "P": ("ピー", "ピイ"), "Q": ("キュー", "キュウ"), "R": ("アール", "アアル"), "S": ("エス", "エス"), "T": ("ティー", "ティイ"),
    "U": ("ユー", "ユウ"), "V": ("ブイ", "ブイ"), "W": ("ダブリュー", "ダブリュウ"), "X": ("エックス", "エックス"), "Y": ("ワイ", "ワイ"),
    "Z": ("ズィー", "ズィイ"),
]

/// カタカナの読みと、アクセントの位置 (何番目の音の後で下がるか)。
public struct Sound: Equatable {
    public var katakana: String
    public var accent: Int
}

extension EnglishReader {
    /// 辞書に無い英単語の読み。「API」のように1文字ずつ読めばよい言葉ではnil
    public func sound(of word: String) -> Sound? {
        // 「TypeScript」は「Type」と「Script」に分ける
        var parts: [String] = []
        for letter in word {
            if letter.isUppercase || parts.isEmpty { parts.append("") }
            parts[parts.count - 1].append(letter)
        }
        guard parts.contains(where: { $0.count > 1 }) else { return nil }
        let katakana = parts.map { $0.count > 1 ? self.katakana(for: $0) : letters[Character($0.uppercased())]?.name ?? "" }.joined()
        return Sound(katakana: katakana, accent: accent(of: katakana))
    }
}

/// 外来語は、後ろから3つ目の音の後で下がることが多い。そこが伸ばす音などのときは、1つ前にずれる。
func accent(of katakana: String) -> Int {
    var sounds: [String] = []
    for character in katakana {
        if "ァィゥェォャュョヮ".contains(character), !sounds.isEmpty {
            sounds[sounds.count - 1].append(character)
        } else {
            sounds.append(String(character))
        }
    }
    var position = max(1, sounds.count - 2)
    // 「イ」は、「パイ」「ジェイ」のように前の音と続けて読むときだけ数える
    while position > 1, ["ー", "ッ", "ン"].contains(sounds[position - 1])
            || sounds[position - 1] == "イ" && !"イキシチニヒミリギジビピィンッー".contains(sounds[position - 2].last!) {
        position -= 1
    }
    return position
}
