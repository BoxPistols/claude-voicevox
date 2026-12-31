import StandIn
import XCTest
@testable import DubKit

final class NetworkTests: XCTestCase {
    private var server: StandIn!

    override func setUpWithError() throws { server = try StandIn() }
    override func tearDown() { server.stop() }

    func testEngineListsVoicesAndSpeaks() async throws {
        let engine = VoiceEngine(.voicevox, address: server.address)
        let running = await engine.isRunning()
        XCTAssertTrue(running)
        let voices = try await engine.voices()
        XCTAssertTrue(voices.contains(.standard))
        XCTAssertFalse(voices.contains { $0.speaker == "歌の人" }, "歌の声は除く")
        await engine.warmUp(.standard)
        let audio = try await engine.speak("C++とRust & Go", voice: .standard, speed: 2,
                                            tuning: Tuning(pitch: 0.05, intonation: 1.2, pause: 0.5))
        XCTAssertEqual(audio.prefix(4), Data("RIFF".utf8))
        let query = try await server.requests("/audio_query")[0]["query"] as! [String: String]
        XCTAssertEqual(query, ["text": "C++とRust & Go", "speaker": "126"])
        let body = try await server.requests("/synthesis")[0]["body"] as! [String: Any]
        XCTAssertEqual(body["speedScale"] as? Double, 2)
        XCTAssertEqual(body["pitchScale"] as? Double, 0.05)
        XCTAssertEqual(body["intonationScale"] as? Double, 1.2)
        XCTAssertEqual(body["pauseLengthScale"] as? Double, 0.5)
    }

    func testEngineProblems() async throws {
        do {
            _ = try await VoiceEngine(.voicevox, address: server.address).speak("読めない文", voice: .standard, speed: 1, tuning: Tuning())
            XCTFail("エラーになるはず")
        } catch { XCTAssertTrue(error is EngineRejected, "その文だけ飛ばせる") }
        let stopped = VoiceEngine(.aivis, address: URL(string: "http://127.0.0.1:9")!)
        let running = await stopped.isRunning()
        XCTAssertFalse(running)
        do {
            _ = try await stopped.voices()
            XCTFail("エラーになるはず")
        } catch { XCTAssertEqual(error as? Problem, Problem("AivisSpeechに接続できません", .openEngine(.aivis))) }
    }

    func testDeepL() async throws {
        let deepL = DeepL(key: " secret:fx\n", address: server.address, retryDelay: 0.01)
        let usage = try await deepL.usage()
        XCTAssertEqual(usage.limit, 500_000)
        let text = try await deepL.translate("Now the cache is managed automatically.", context: "題名")
        XCTAssertEqual(text, "これで、キャッシュは自動で管理されます。")
        let body = try await server.requests("/v2/translate")[0]["body"] as! [String: Any]
        XCTAssertEqual(body["context"] as? String, "題名")
        XCTAssertEqual(body["target_lang"] as? String, "JA")
        XCTAssertEqual((body["custom_instructions"] as? [String])?.count, 4)
        // 混雑ならやり直し、訳し方の指示が使えなければ外す
        _ = try await deepL.translate("BUSY", context: "")
        _ = try await deepL.translate("PLAIN", context: "")
        for (key, text, message) in [("secret:fx", "QUOTA", "DeepLの今月の利用枠を使い切りました"), ("wrong", "x", "DeepLのAPIキーが正しくありません")] {
            do {
                _ = try await DeepL(key: key, address: server.address, retryDelay: 0.01).translate(text, context: "")
                XCTFail("エラーになるはず")
            } catch { XCTAssertEqual((error as? Problem)?.message, message) }
        }
    }
}

final class TranslationMemoryTests: XCTestCase {
    func testKeepsTranslationsBetweenLaunches() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var calls = 0
        for _ in 0..<2 {
            let memory = TranslationMemory(videoID: "abcdefghijk", folder: folder)
            let text = try await memory.translation(of: "Hello") { calls += 1; return "こんにちは" }
            XCTAssertEqual(text, "こんにちは")
        }
        XCTAssertEqual(calls, 1)
        // 失敗は覚えない
        let memory = TranslationMemory(videoID: "abcdefghijk", folder: folder)
        do {
            _ = try await memory.translation(of: "Bye") { throw Problem("失敗") }
            XCTFail("エラーになるはず")
        } catch {}
        let text = try await memory.translation(of: "Bye") { "さようなら" }
        XCTAssertEqual(text, "さようなら")
    }
}

/// 本物のエンジンで確かめる。KOEKAE_ENGINE=http://127.0.0.1:50021 swift test --filter RealEngineTests
final class RealEngineTests: XCTestCase {
    func testSpeaksWithEveryListedVoiceKind() async throws {
        guard let text = ProcessInfo.processInfo.environment["KOEKAE_ENGINE"], let address = URL(string: text) else {
            throw XCTSkip("KOEKAE_ENGINEが未指定")
        }
        let engine = VoiceEngine(.voicevox, address: address)
        let voices = try await engine.voices()
        XCTAssertGreaterThan(voices.count, 100)
        XCTAssertTrue(voices.contains(.standard))
        XCTAssertGreaterThan(voices.filter { $0.pitch != nil }.count, 100)
        func seconds(speed: Double) async throws -> Double {
            let line = Readings().apply(to: "npmでNext.jsを入れると、cacheが使えます。")
            return Double(try await engine.speak(line, voice: .standard, speed: speed, tuning: Tuning()).count - 44) / 48_000
        }
        let normal = try await seconds(speed: 1), fast = try await seconds(speed: 2)
        XCTAssertGreaterThan(normal, 2)
        XCTAssertEqual(fast / normal, 0.5, accuracy: 0.08)
    }
}
