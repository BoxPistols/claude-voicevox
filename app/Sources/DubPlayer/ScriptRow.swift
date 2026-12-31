import DubKit

/// 台本の1行。
public struct ScriptRow: Identifiable, Equatable {
    public var id: LineID
    public var start: Double
    public var text: String
    /// 訳が済んでいるか。まだなら、段落の元の文を1行で見せる
    public var isReady: Bool

    /// 「1:05」のような、動画の中の時刻
    public var clock: String {
        let s = Int(start), two = { (n: Int) in (n < 10 ? "0" : "") + "\(n)" }
        return s >= 3600 ? "\(s / 3600):\(two(s / 60 % 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
    }
}

extension DubController {
    public var rows: [ScriptRow] {
        script.flatMap { passage in
            passage.lines?.map { ScriptRow(id: $0.id, start: $0.start, text: $0.text, isReady: true) }
                ?? [ScriptRow(id: LineID(passage.id, 0), start: passage.start, text: passage.source ?? "", isReady: false)]
        }
    }
}
