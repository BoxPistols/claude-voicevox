import DubKit
import Foundation
import XCTest
@testable import DeviceVoice

final class DeviceVoiceTests: XCTestCase {
    /// 声のデータの置き場所。前に取得してあれば、それを使う
    private func voices() async throws -> URL {
        #if canImport(Combine)
        let store = await VoiceStore()
        let isReady = await store.download(VoicePack.containing(.standard)!), problem = await store.problem
        XCTAssertTrue(isReady, "\(String(describing: problem))")
        return await store.folder
        #else
        return URL(fileURLWithPath: ProcessInfo.processInfo.environment["VOICES"]!)
        #endif
    }

    func testEveryVoiceIsListedOnce() {
        XCTAssertEqual(VoicePack.all.map(\.id), Array(0...25))
        XCTAssertEqual(VoicePack.voices.count, 128)
        XCTAssertEqual(Set(VoicePack.voices.map(\.id)).count, 128)
        XCTAssertEqual(VoicePack.containing(.standard)?.id, 24)
        XCTAssertTrue(VoicePack.voices.contains(.standard))
        // 名前に空白や記号が入っているもの
        let names = VoicePack.voices.map(\.name)
        for name in ["†聖騎士 紅桜†", "後鬼（人間（怒り）ver.）", "ナースロボ＿タイプＴ（内緒話）", "ブイブイ・コバコ", "No.7（読み聞かせ）"] {
            XCTAssertTrue(names.contains(name), name)
        }
    }

    func testReadsAloud() async throws {
        let maker = DeviceVoice(folder: try await voices())
        let isRunning = await maker.isRunning(), found = await maker.voices()
        XCTAssertTrue(isRunning)
        XCTAssertTrue(found.contains(.standard))
        let text = "今日は、Reactの新しいコンパイラーを紹介します。設定ファイルを開いて、1行だけ書き足してください。"
        await maker.warmUp(.standard)
        func seconds(_ wave: Data) -> Double { Double(wave.count - 44) / 48_000 }
        let started = Date()
        let plain = try await maker.speak(text, voice: .standard, speed: 1, tuning: Tuning())
        let cost = Date().timeIntervalSince(started)
        XCTAssertEqual(plain.prefix(4), Data("RIFF".utf8))
        XCTAssertEqual(seconds(plain), 8, accuracy: 2)
        print(String(format: "声づくり: %.1f秒の声を%.1f秒で作成", seconds(plain), cost))

        let fast = try await maker.speak(text, voice: .standard, speed: 1.6, tuning: Tuning())
        XCTAssertEqual(seconds(fast), seconds(plain) / 1.6, accuracy: 0.3)
        let slowPause = try await maker.speak(text, voice: .standard, speed: 1, tuning: Tuning(pause: 2))
        XCTAssertGreaterThan(seconds(slowPause), seconds(plain) + 0.3)
        // メモリーが足りなくなった後も、読み込み直して続ける
        await maker.rest()
        let again = try await maker.speak(text, voice: .standard, speed: 1, tuning: Tuning())
        XCTAssertEqual(seconds(again), seconds(plain), accuracy: 0.01)
    }

    /// 辞書に無い英単語を、1文字ずつ読まない
    func testReadsEnglishWords() async throws {
        _ = try await voices()
        let core = try Core(dictionary: XCTUnwrap(DeviceVoice.dictionary))
        func kana(_ text: String) throws -> String {
            try core.reading(of: text).flatMap { $0["moras"] as! [[String: Any]] }.compactMap { $0["text"] as? String }.joined()
        }
        XCTAssertEqual(try kana("Zustandを使う"), "ズスタンドオツカウ")
        XCTAssertEqual(try kana("Server Componentsの話"), "サアバアコンポネンツノハナシ")
        XCTAssertEqual(try kana("APIを呼ぶ"), "エエピイアイオヨブ")
    }

    func testSkipsWhatCannotBeRead() async throws {
        let maker = DeviceVoice(folder: try await voices())
        do {
            _ = try await maker.speak("…", voice: .standard, speed: 1, tuning: Tuning())
            XCTFail("読めるはずがない")
        } catch let error as Unreadable {
            XCTAssertEqual(error.problem.remedy, .chooseVoice)
        }
    }

    func testTellsWhatIsMissing() async throws {
        let maker = DeviceVoice(folder: URL(fileURLWithPath: "/no/such/folder"))
        let isRunning = await maker.isRunning(), voices = await maker.voices()
        XCTAssertFalse(isRunning)
        XCTAssertEqual(voices, [])
        XCTAssertEqual(maker.notRunning.remedy, .chooseVoice)
        do {
            _ = try await maker.speak("声が無い", voice: .standard, speed: 1, tuning: Tuning())
            XCTFail("読めるはずがない")
        } catch let error as Problem {
            XCTAssertEqual(error, maker.missing(.standard))
        }
    }

    func testStopsWaitingWhenNoLongerNeeded() async throws {
        let maker = DeviceVoice(folder: try await voices())
        let task = Task {
            while !Task.isCancelled { await Task.yield() } // 順番が来る前に、要らなくなった
            return try await maker.speak("もう要らない文", voice: .standard, speed: 1, tuning: Tuning())
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("作らなくてよい")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }
}
