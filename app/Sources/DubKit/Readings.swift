import Foundation

/// 用語の読み。声に渡す直前に置き換え、台本の表示は変えない。
public struct Readings: Sendable {
    /// VOICEVOX 0.27で読みを確かめ、間違えた技術用語だけを載せている。
    public static let standard: [String: String] = [
        "Kubernetes": "クバネティス", "k8s": "クバネティス", "nginx": "エンジンエックス", "npm": "エヌピーエム",
        "pnpm": "ピーエヌピーエム", "npx": "エヌピーエックス", "Vite": "ヴィート", "Vitest": "ヴィーテスト",
        "JSON": "ジェイソン", "YAML": "ヤムル", "TOML": "トムル", "REST": "レスト", "SaaS": "サース", "PaaS": "パース",
        "RAG": "ラグ", "LoRA": "ローラ", "DOM": "ドム", "RAM": "ラム", "ROM": "ロム", "README": "リードミー",
        "null": "ヌル", "cache": "キャッシュ", "queue": "キュー", "tuple": "タプル", "agent": "エージェント",
        "agents": "エージェンツ", "localhost": "ローカルホスト", "tsconfig": "ティーエスコンフィグ", "C#": "シーシャープ",
        "n8n": "エヌエイトエヌ", "Zapier": "ザピアー", "sudo": "スードゥー",
    ]

    private let words: [String: String]
    private let pattern: NSRegularExpression

    /// 自分で決めた読みは、用意した読みより優先する。
    public init(custom: [String: String] = [:]) {
        var words: [String: String] = [:]
        // 大文字と小文字は区別しない。自分で決めた読みを後から入れて、上書きする
        for list in [Readings.standard, custom] {
            for (word, reading) in list.sorted(by: { $0.key < $1.key }) where !word.isEmpty { words[word.lowercased()] = reading }
        }
        self.words = words
        // 長い語から順に比べ、英数字の途中では置き換えない
        let choices = words.keys.sorted { ($0.count, $0) > ($1.count, $1) }.map { word -> String in
            let edge = { (c: Character?) in c.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
            return (edge(word.first) ? "(?<![A-Za-z0-9])" : "") + NSRegularExpression.escapedPattern(for: word)
                + (edge(word.last) ? "(?![A-Za-z0-9])" : "")
        }
        // 語と語尾を1度に調べる。語尾を先に置き換えると、自分で決めた「Next.js」などが見つからなくなる
        pattern = regex((["(?i:\(choices.joined(separator: "|")))"] + Readings.suffixes.map { "(\($0.0))" }).joined(separator: "|"))
    }

    private static let suffixes = [
        (#"(?<=[A-Za-z])\.(?i:js)(?![A-Za-z])"#, "ジェイエス"),
        (#"\.(?i:json)(?![A-Za-z])"#, "ドットジェイソン"),
        (#"\.env(?![A-Za-z])"#, "ドットエンブ"),
        (#"(?<=[0-9]) ?ms(?![A-Za-z])"#, "ミリ秒"),
    ]

    public func apply(to text: String) -> String {
        let source = text as NSString
        var output = "", position = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let word = source.substring(with: match.range)
            let suffix = Readings.suffixes.indices.first { match.range(at: $0 + 1).location != NSNotFound }
            output += source.substring(with: NSRange(location: position, length: match.range.location - position))
            output += suffix.map { Readings.suffixes[$0].1 } ?? words[word.lowercased()] ?? word
            position = match.range.upperBound
        }
        return output + source.substring(from: position)
    }
}
