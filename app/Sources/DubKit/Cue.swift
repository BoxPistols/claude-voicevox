import Foundation

/// 字幕の1区切り。自動字幕では単語ごとの時刻も分かる。
public struct Cue: Equatable, Sendable {
    public struct Word: Equatable, Sendable {
        public var text: String
        public var start: Double
        public var end: Double
        public init(_ text: String, _ start: Double, _ end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }
    public var words: [Word]

    public init(words: [Word]) { self.words = words }
    public init(_ text: String, _ start: Double, _ end: Double) { words = [Word(text, start, end)] }
}

private struct TimedTextFile: Decodable {
    struct Event: Decodable {
        struct Segment: Decodable {
            var utf8: String?
            var tOffsetMs: Double?
        }
        var tStartMs: Double?
        var dDurationMs: Double?
        var segs: [Segment]?
    }
    var events: [Event]?
}

/// YouTubeの字幕 (json3) を読む。
public func parseCaptions(json3 data: Data) throws -> [Cue] {
    guard let file = try? JSONDecoder().decode(TimedTextFile.self, from: data) else {
        throw Problem("字幕の形式を読み取れませんでした")
    }
    let events = (file.events ?? []).filter { event in
        (event.segs ?? []).contains { !($0.utf8 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    return events.enumerated().map { i, event in
        let start = (event.tStartMs ?? 0) / 1000
        // 自動字幕は2行ずつ重ねて表示されるため、表示時間は次の行の途中まで続く。次の行の始まりで打ち切る
        let next = i + 1 < events.count ? (events[i + 1].tStartMs ?? 0) / 1000 : .infinity
        let shown = start + (event.dDurationMs ?? 0) / 1000
        let end = max(start, next > start ? min(shown, next) : shown)
        let segments = (event.segs ?? []).filter { !($0.utf8 ?? "").isEmpty }
        // 途中の時刻が無ければ、分けずに1つの文章とみなす。分けると、最後のほかは長さが0になる
        guard segments.contains(where: { $0.tOffsetMs != nil }) else {
            let text = segments.compactMap(\.utf8).joined()
            return Cue(text, start, min(end, start + longestSpeech(text)))
        }
        let starts = segments.map { min(end, start + ($0.tOffsetMs ?? 0) / 1000) }
        return Cue(words: segments.enumerated().map { n, segment in
            let text = segment.utf8 ?? ""
            let until = n + 1 < starts.count ? max(starts[n], starts[n + 1]) : end
            return Cue.Word(text, starts[n], min(until, starts[n] + longestSpeech(text)))
        })
    }
}

/// ゆっくり話しても、これより長くはかからない (秒)。字幕は話し終わっても出たままのことがある。
private func longestSpeech(_ text: String) -> Double {
    max(1, text.unicodeScalars.reduce(0) { $0 + ($1.value >= 0x2E80 ? 0.35 : 0.15) })
}
