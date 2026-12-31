import Foundation

/// 1文字ごとに、話された時刻を持つ文章。文に区切った後も、映像のどこにあたるかが分かる。
struct TimedText {
    private(set) var units: [UInt16] = []
    private(set) var starts: [Double] = []
    private(set) var ends: [Double] = []

    init() {}

    init(_ text: String, _ start: Double, _ end: Double) {
        units = Array(text.utf16)
        let step = units.isEmpty ? 0 : (end - start) / Double(units.count)
        starts = units.indices.map { start + step * Double($0) }
        ends = units.indices.map { start + step * Double($0 + 1) }
    }

    init(_ words: [Cue.Word]) {
        for word in words { append(TimedText(word.text, word.start, word.end)) }
    }

    var text: String { String(decoding: units, as: UTF16.self) }
    var count: Int { units.count }
    var isEmpty: Bool { units.isEmpty }
    var start: Double { starts.first ?? 0 }
    var end: Double { ends.last ?? 0 }

    mutating func append(_ other: TimedText) {
        units += other.units
        starts += other.starts
        ends += other.ends
    }

    /// 日本語はそのまま、英単語どうしは空白を入れてつなぐ。
    mutating func join(_ other: TimedText) {
        if let last = units.last, let first = other.units.first, TimedText.isLatin(last, trailing: true),
           TimedText.isLatin(first, trailing: false) {
            append(TimedText(" ", end, end))
        }
        append(other)
    }

    private static func isLatin(_ unit: UInt16, trailing: Bool) -> Bool {
        switch unit {
        case 48...57, 65...90, 97...122: return true
        case 44, 46, 33, 63, 39, 34, 41: return trailing // , . ! ? ' " )
        case 40: return !trailing
        default: return unit >= 0xC0 && unit < 0x250 // é など
        }
    }

    /// 先頭のn文字を切り離して返す。
    mutating func cut(_ n: Int) -> TimedText {
        var head = TimedText()
        head.units = Array(units[..<n])
        head.starts = Array(starts[..<n])
        head.ends = Array(ends[..<n])
        units.removeFirst(n)
        starts.removeFirst(n)
        ends.removeFirst(n)
        return head
    }

    mutating func replace(_ pattern: NSRegularExpression, with replacement: String) {
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: count))
        for match in matches.reversed() where match.range.length > 0 {
            let range = Range(match.range)!
            let new = TimedText(replacement, starts[range.lowerBound], ends[range.upperBound - 1])
            units.replaceSubrange(range, with: new.units)
            starts.replaceSubrange(range, with: new.starts)
            ends.replaceSubrange(range, with: new.ends)
        }
    }

    func trimmed() -> TimedText {
        func isSpace(_ u: UInt16) -> Bool { u == 32 || (9...13).contains(u) || u == 0x3000 }
        guard let first = units.firstIndex(where: { !isSpace($0) }),
              let last = units.lastIndex(where: { !isSpace($0) }) else { return TimedText() }
        var copy = self
        _ = copy.cut(first)
        return copy.cut(last - first + 1)
    }
}

func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern, options: options)
}

extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil
    }
}
