import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 声を作るアプリ。どちらも同じ形式のAPIを持つ。
public enum EngineKind: String, Codable, CaseIterable, Sendable {
    case voicevox, aivis

    public var name: String { self == .voicevox ? "VOICEVOX" : "AivisSpeech" }
    public var defaultAddress: URL { URL(string: self == .voicevox ? "http://127.0.0.1:50021" : "http://127.0.0.1:10101")! }
}

/// 声。1人の話者が、話し方 (スタイル) ごとに別の声を持つ。
public struct Voice: Codable, Hashable, Identifiable, Sendable {
    public var engine: EngineKind
    public var styleID: Int
    public var speaker: String
    public var style: String

    public init(engine: EngineKind, styleID: Int, speaker: String, style: String) {
        self.engine = engine
        self.styleID = styleID
        self.speaker = speaker
        self.style = style
    }

    public var id: String { "\(engine.rawValue)-\(styleID)" }
    /// 「ノーマル」しか無い話者が多いため、そのときは名前だけにする
    public var name: String { ["ノーマル", "ふつう"].contains(style) ? speaker : "\(speaker)（\(style)）" }
    /// 録音を公開するときに書く表記。話し方の名前は付けない
    public var credit: String { "\(engine.name):\(Voice.credits[speaker] ?? speaker)" }
    /// 規約で決められた表記が、話者の名前と違うもの
    private static let credits = [
        "もち子さん": "もち子(cv 明日葉よもぎ)", "Voidoll": "Voidoll(CV:丹下桜)", "ユーレイちゃん": "ユーレイちゃん(CV:神崎零)",
        "里石ユカ": "里石ユカ（つぼみ）",
    ]

    /// 声の高さの中央値 (Hz)。測っていない声ではnil
    public var pitch: Int? { engine == .voicevox ? measuredPitch[styleID] : nil }

    public static let standard = Voice(engine: .voicevox, styleID: 126, speaker: "里石ユカ", style: "つぼみ")
}

/// 高さの近い声のまとまり。
public struct VoiceGroup: Identifiable {
    public var id: String
    public var voices: [Voice]

    /// 高い声が耳につらいときに選びやすいよう、低い声から並べる。
    public static func byPitch(_ voices: [Voice]) -> [VoiceGroup] {
        let sorted = voices.sorted { ($0.pitch ?? .max, $0.speaker) < ($1.pitch ?? .max, $1.speaker) }
        return [
            VoiceGroup(id: "低い声", voices: sorted.filter { $0.pitch ?? .max < 170 }),
            VoiceGroup(id: "中くらいの声", voices: sorted.filter { (170..<270).contains($0.pitch ?? 0) }),
            VoiceGroup(id: "高い声", voices: sorted.filter { (270..<Int.max).contains($0.pitch ?? 0) }),
            VoiceGroup(id: "高さを測っていない声", voices: sorted.filter { $0.pitch == nil }),
        ].filter { !$0.voices.isEmpty }
    }
}

/// 声ごとの話し方の調整。
public struct Tuning: Codable, Equatable, Sendable {
    public var pitch: Double
    public var intonation: Double
    public var pause: Double

    public init(pitch: Double = 0, intonation: Double = 1, pause: Double = 1) {
        self.pitch = pitch
        self.intonation = intonation
        self.pause = pause
    }

    public static let pitchRange = -0.15...0.15
    public static let intonationRange = 0.0...2.0
    public static let pauseRange = 0.0...2.0
}

/// 名前を付けて残した声。声と話し方と速さをまとめて切り替える。
public struct VoiceSet: Codable, Equatable, Sendable {
    public var voice: Voice
    public var speed: Double
    public var tuning: Tuning

    public init(voice: Voice, speed: Double, tuning: Tuning) {
        self.voice = voice
        self.speed = speed
        self.tuning = tuning
    }

    public var name: String { "\(voice.name) \(String(format: "%.1f", speed))倍" }
}

/// 声を作るもの。Macでは別に開いてあるアプリ、iPhoneではアプリに組み込んだ部品が受け持つ。
public protocol VoiceMaker: Sendable {
    func isRunning() async -> Bool
    func voices() async throws -> [Voice]
    /// 最初の1文が遅れないよう、声のデータを先に読み込む
    func warmUp(_ voice: Voice) async
    /// WAVを返す。その文だけ読めないときは、Unreadableを投げる
    func speak(_ text: String, voice: Voice, speed: Double, tuning: Tuning) async throws -> Data

    /// 動いていないときの案内
    var notRunning: Problem { get }
    /// その声が無いときの案内
    func missing(_ voice: Voice) -> Problem
}

/// 読めなかった文。その文だけ飛ばして続ける。
public struct Unreadable: Error {
    /// 続けて読めないときの案内
    public let problem: Problem
    public init(_ problem: Problem) { self.problem = problem }
}

/// VOICEVOXかAivisSpeechに声を作ってもらう。
public struct VoiceEngine: VoiceMaker {
    public let kind: EngineKind
    public let address: URL

    public init(_ kind: EngineKind, address: URL? = nil) {
        self.kind = kind
        self.address = address ?? kind.defaultAddress
    }

    public var notRunning: Problem { Problem("\(kind.name)が起動していません", .openEngine(kind)) }

    public func missing(_ voice: Voice) -> Problem {
        Problem("今の\(kind.name)に「\(voice.name)」が入っていません。\(kind.name)を新しくするか、別の声を選んでください", .chooseVoice)
    }

    public func isRunning() async -> Bool {
        (try? await send("GET", "version", timeout: 2)) != nil
    }

    public func voices() async throws -> [Voice] {
        struct Speaker: Decodable {
            struct Style: Decodable { var name: String; var id: Int; var type: String? }
            var name: String
            var styles: [Style]
        }
        let speakers = try JSONDecoder().decode([Speaker].self, from: await send("GET", "speakers", timeout: 20))
        return speakers.flatMap { speaker in
            // 種別は増えることがある (0.27でstreaming_talkが加わった) ため、歌の声だけを除く
            speaker.styles.filter { !["sing", "singing_teacher", "frame_decode"].contains($0.type ?? "talk") }
                .map { Voice(engine: kind, styleID: $0.id, speaker: speaker.name, style: $0.name) }
        }
    }

    public func warmUp(_ voice: Voice) async {
        _ = try? await send("POST", "initialize_speaker", ["speaker": "\(voice.styleID)", "skip_reinit": "true"], timeout: 60)
    }

    public func speak(_ text: String, voice: Voice, speed: Double, tuning: Tuning) async throws -> Data {
        let speaker = ["speaker": "\(voice.styleID)"]
        let query = try await send("POST", "audio_query", speaker.merging(["text": text]) { a, _ in a })
        guard var body = try JSONSerialization.jsonObject(with: query) as? [String: Any] else {
            throw Problem("\(kind.name)の応答を読み取れませんでした")
        }
        body["speedScale"] = speed
        body["pitchScale"] = tuning.pitch
        body["intonationScale"] = tuning.intonation
        body["pauseLengthScale"] = tuning.pause
        // 文と文の間も「間」に合わせる
        body["postPhonemeLength"] = 0.1 * tuning.pause
        return try await send("POST", "synthesis", speaker, body: JSONSerialization.data(withJSONObject: body))
    }

    private func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: Data? = nil,
                      timeout: Double = 120) async throws -> Data {
        var parts = URLComponents(url: address.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // 「+」は空白と解釈されるため、記号のまま届くようにする (C++など)
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!, timeoutInterval: timeout)
        request.httpMethod = method
        if method == "POST" {
            request.httpBody = body ?? Data()
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw Problem("\(kind.name)に接続できません", .openEngine(kind))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw Unreadable(Problem("\(kind.name)で声を作れません。\(kind.name)を開き直すか、別の声を選んでください", .chooseVoice))
        }
        return data
    }
}
