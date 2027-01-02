import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// DeepLで、話し言葉の日本語に訳す。
public struct DeepL: Sendable {
    static let style = [
        "技術解説の動画を、日本語で話して聞かせる自然な話し言葉に訳す。直訳や翻訳調を避け、文末は「です・ます」にする。",
        "耳で聞いて分かるよう、長い文は短く分け、日本語で不要な代名詞は省く。",
        "Um、you know などの言いよどみと、同じ語の言い直しは訳さない。",
        "製品名、ライブラリ名、関数名、コマンド名は訳さず、元の表記のまま残す。",
    ]

    private let key: String
    private let address: URL
    private let retryDelay: Double

    public init(key: String, address: URL? = nil, retryDelay: Double = 1) {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // 無料版のキーは末尾が「:fx」で、接続先が違う
        self.address = address ?? URL(string: self.key.hasSuffix(":fx") ? "https://api-free.deepl.com" : "https://api.deepl.com")!
        self.retryDelay = retryDelay
    }

    /// 貼り付けた文字からキーを取り出し、使えることを確かめる。
    public static func checkedKey(_ text: String) async throws -> String {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.range(of: "^[A-Za-z0-9:_-]{10,}$", options: .regularExpression) != nil else {
            throw Problem("DeepLのAPIキーの形ではありません。前後の文字まで選んでいないか確かめてください")
        }
        _ = try await DeepL(key: key).usage()
        return key
    }

    /// 訳し方の指示が変わったら、保存した訳を使わないための目印
    public static var version: String { style.joined() }

    public func translate(_ text: String, context: String) async throws -> String {
        struct Body: Encodable {
            var text: [String]
            var target_lang = "JA"
            var context: String
            var formality = "prefer_more"
            var split_sentences = "nonewlines"
            var model_type = "prefer_quality_optimized"
            var custom_instructions: [String]?
        }
        struct Answer: Decodable {
            struct Item: Decodable { var text: String }
            var translations: [Item]
        }
        var body = Body(text: [text], context: context, custom_instructions: DeepL.style)
        var delay = retryDelay
        for attempt in 0..<5 {
            let (status, data) = try await send("v2/translate", JSONEncoder().encode(body), lastTry: attempt == 4)
            if status == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data), let first = answer.translations.first {
                return first.text
            } else if status == 400, body.custom_instructions != nil {
                body.custom_instructions = nil // 訳し方の指示が使えない契約もある
                continue
            } else if status != 0, status != 429, status < 500 {
                throw problem(status)
            }
            try await Task.sleep(nanoseconds: UInt64(delay * 1e9))
            delay *= 2
        }
        throw Problem("DeepLが混み合っています。時間をおいて試してください", .retry)
    }

    /// 今月使った文字数と上限。キーが正しいかの確認にも使う。
    public func usage() async throws -> (used: Int, limit: Int) {
        struct Usage: Decodable { var character_count: Int; var character_limit: Int }
        let (status, data) = try await send("v2/usage", nil, lastTry: true)
        guard status == 200, let usage = try? JSONDecoder().decode(Usage.self, from: data) else { throw problem(status) }
        return (usage.character_count, usage.character_limit)
    }

    private func problem(_ status: Int) -> Problem {
        switch status {
        case 401, 403: return Problem("DeepLのAPIキーが正しくありません", .openTranslationSettings)
        case 456: return Problem("DeepLの今月の利用枠を使い切りました")
        default: return Problem("DeepLで翻訳できませんでした（HTTP \(status)）", .retry)
        }
    }

    private func send(_ path: String, _ body: Data?, lastTry: Bool) async throws -> (Int, Data) {
        var request = URLRequest(url: address.appendingPathComponent(path), timeoutInterval: 60)
        request.setValue("DeepL-Auth-Key " + key, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch let error as URLError where error.code != .cancelled {
            if lastTry { throw Problem("DeepLに接続できません。ネットワークを確認してください", .retry) }
            return (0, Data())
        }
    }
}
