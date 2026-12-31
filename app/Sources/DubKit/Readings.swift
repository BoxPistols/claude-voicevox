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
    private let pattern: NSRegularExpression?

    /// 自分で決めた読みは、用意した読みより優先する。
    public init(custom: [String: String] = [:]) {
        var words: [String: String] = [:]
        for (word, reading) in Readings.standard.merging(custom, uniquingKeysWith: { _, new in new })
        where !word.isEmpty { words[word.lowercased()] = reading }
        self.words = words
        // 長い語から順に比べ、英数字の途中では置き換えない
        let choices = words.keys.sorted { ($0.count, $0) > ($1.count, $1) }.map { word -> String in
            let edge = { (c: Character?) in c.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
            return (edge(word.first) ? "(?<![A-Za-z0-9])" : "") + NSRegularExpression.escapedPattern(for: word)
                + (edge(word.last) ? "(?![A-Za-z0-9])" : "")
        }
        pattern = choices.isEmpty ? nil : regex(choices.joined(separator: "|"), [.caseInsensitive])
    }

    private static let suffixes: [(NSRegularExpression, String)] = [
        (regex(#"(?<=[A-Za-z])\.js(?![A-Za-z])"#, [.caseInsensitive]), "ジェイエス"),
        (regex(#"\.json(?![A-Za-z])"#, [.caseInsensitive]), "ドットジェイソン"),
        (regex(#"\.env(?![A-Za-z])"#), "ドットエンブ"),
        (regex(#"(?<=[0-9]) ?ms(?![A-Za-z])"#), "ミリ秒"),
    ]

    public func apply(to text: String) -> String {
        var result = text
        for (suffix, reading) in Readings.suffixes {
            result = suffix.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: result.utf16.count),
                                                     withTemplate: NSRegularExpression.escapedTemplate(for: reading))
        }
        guard let pattern else { return result }
        let source = result as NSString
        var output = "", position = 0
        for match in pattern.matches(in: result, range: NSRange(location: 0, length: source.length)) {
            let word = source.substring(with: match.range)
            output += source.substring(with: NSRange(location: position, length: match.range.location - position))
            output += words[word.lowercased()] ?? word
            position = match.range.upperBound
        }
        return output + source.substring(from: position)
    }
}
