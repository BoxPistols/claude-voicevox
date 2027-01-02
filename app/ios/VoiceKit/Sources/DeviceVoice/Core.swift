import DubKit
import EnglishReading
import Foundation
import voicevox_core

/// VOICEVOX CORE。文の読みを調べ、声を作る。
///
/// どの関数も、終わるまで呼んだ所を待たせる。1つの列に並べて使う。
final class Core {
    struct Failure: LocalizedError {
        let code: Int32
        var errorDescription: String? { String(cString: voicevox_error_result_to_message(code)) }
    }

    private let dictionary: OpaquePointer
    private let synthesizer: OpaquePointer
    /// 辞書に加えた、英単語の読み
    private let english = voicevox_user_dict_new()
    private let none = voicevox_user_dict_new()
    private var seen: Set<String> = []
    private var model: (file: URL, id: uuid_t)?

    init(dictionary folder: URL) throws {
        var runtime, dictionary, synthesizer: OpaquePointer?
        try check(voicevox_onnxruntime_init_once(&runtime))
        try check(voicevox_open_jtalk_rc_new(folder.path, &dictionary))
        var options = voicevox_make_default_initialize_options()
        options.acceleration_mode = Int32(VOICEVOX_ACCELERATION_MODE_CPU.rawValue)
        options.cpu_num_threads = Core.fastCores
        let result = voicevox_synthesizer_new(runtime, dictionary, options, &synthesizer)
        guard result == 0 else {
            voicevox_open_jtalk_rc_delete(dictionary)
            throw Failure(code: result)
        }
        self.dictionary = dictionary!
        self.synthesizer = synthesizer!
    }

    deinit {
        voicevox_synthesizer_delete(synthesizer)
        voicevox_open_jtalk_rc_delete(dictionary)
        voicevox_user_dict_delete(english)
        voicevox_user_dict_delete(none)
    }

    /// 速いほうのコアの数。遅いコアにも分けると、待ち合わせのぶん、かえって遅くなる。
    private static var fastCores: UInt16 {
        #if canImport(Darwin)
        var count: Int32 = 0, size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 { return UInt16(count) }
        #endif
        return 0 // COREに任せる
    }

    /// 声のデータを読み込む。前に使っていたものは片付ける。
    func load(_ file: URL) throws {
        guard file != model?.file else { return }
        unload()
        var opened: OpaquePointer?
        try check(voicevox_voice_model_file_open(file.path, &opened))
        defer { voicevox_voice_model_file_delete(opened) }
        var id = UUID().uuid
        voicevox_voice_model_file_id(opened, &id)
        try check(voicevox_synthesizer_load_voice_model(synthesizer, opened, voicevox_make_default_load_voice_model_options()))
        model = (file, id)
    }

    func unload() {
        guard var id = model?.id else { return }
        _ = voicevox_synthesizer_unload_voice_model(synthesizer, &id)
        model = nil
    }

    // MARK: 読み

    /// 文の読み。アクセント句ごとに、音を並べたもの。
    func reading(of text: String) throws -> [[String: Any]] {
        try learnWords(in: text)
        return try splitBetweenEnglishWords(text).flatMap(analyze)
    }

    private func analyze(_ text: String) throws -> [[String: Any]] {
        try array(take { voicevox_open_jtalk_rc_analyze(dictionary, text, &$0) })
    }

    /// 辞書に無い英単語の読みを、辞書に加える。
    private func learnWords(in text: String) throws {
        let new = Set(englishWords(in: text)).subtracting(seen)
        guard !new.isEmpty else { return }
        seen.formUnion(new)
        // 前に加えた短い単語に引きずられないよう、元の辞書で調べる
        try check(voicevox_open_jtalk_rc_use_user_dict(dictionary, none))
        for word in new {
            let sounds = try analyze(word).flatMap { $0["moras"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }
            guard sounds.joined() == spelledOut(word), let sound = EnglishReader.shared?.sound(of: word) else { continue }
            word.withCString { word in
                sound.katakana.withCString { katakana in
                    var entry = voicevox_user_dict_word_make(word, katakana, UInt(sound.accent)), id = UUID().uuid
                    entry.priority = 10
                    // 加えられない読みなら、1文字ずつ読む
                    _ = voicevox_user_dict_add_word(english, &entry, &id)
                }
            }
        }
        try check(voicevox_open_jtalk_rc_use_user_dict(dictionary, english))
    }

    // MARK: 声

    /// WAVを返す。
    func speak(_ text: String, style: Int, speed: Double, tuning: Tuning) throws -> Data {
        let style = UInt32(style), reading = try json(reading(of: text))
        // 声ごとの、音の長さと高さを決める
        var phrases = try array(take { voicevox_synthesizer_replace_mora_data(synthesizer, reading, style, &$0) })
        for i in phrases.indices {
            guard var pause = phrases[i]["pause_mora"] as? [String: Any], let length = pause["vowel_length"] as? Double else { continue }
            pause["vowel_length"] = length * tuning.pause
            phrases[i]["pause_mora"] = pause
        }
        var query = try object(take { try voicevox_audio_query_create_from_accent_phrases(json(phrases), &$0) })
        query["speedScale"] = speed
        query["pitchScale"] = tuning.pitch
        query["intonationScale"] = tuning.intonation
        // 文と文の間も「間」に合わせる
        query["postPhonemeLength"] = 0.1 * tuning.pause

        var size = 0, wave: UnsafeMutablePointer<UInt8>?
        try check(voicevox_synthesizer_synthesis(synthesizer, json(query), style, voicevox_make_default_synthesis_options(), &size, &wave))
        defer { voicevox_bytes_free(wave) }
        return Data(bytes: wave!, count: size)
    }
}

// MARK: - C言語の関数とのやり取り

private func check(_ code: Int32) throws {
    if code != 0 { throw Core.Failure(code: code) }
}

/// COREが作った文字列を受け取り、元のほうは片付ける。
private func take(_ make: (inout UnsafeMutablePointer<CChar>?) throws -> Int32) throws -> String {
    var text: UnsafeMutablePointer<CChar>?
    try check(make(&text))
    defer { voicevox_string_free(text) }
    return String(cString: text!)
}

private struct Unexpected: Error {}

private func array(_ text: String) throws -> [[String: Any]] {
    guard let value = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] else { throw Unexpected() }
    return value
}

private func object(_ text: String) throws -> [String: Any] {
    guard let value = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw Unexpected() }
    return value
}

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
}
