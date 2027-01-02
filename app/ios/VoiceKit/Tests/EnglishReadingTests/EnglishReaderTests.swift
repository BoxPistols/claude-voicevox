import Foundation
import XCTest
@testable import EnglishReading

final class EnglishReaderTests: XCTestCase {
    /// VOICEVOXのkanalizer (Python版) と同じ読みになる
    func testReadsLikeTheOriginal() throws {
        let reader = try XCTUnwrap(EnglishReader.shared)
        XCTAssertEqual(reader.katakana(for: "kanalizer"), "カナライザー")
        // 「PAIRS=表のファイル」を付けると、「単語<タブ>読み」を並べた表のすべてを比べる
        guard let file = ProcessInfo.processInfo.environment["PAIRS"] else { return }
        for pair in try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map({ $0.split(separator: "\t") }) {
            XCTAssertEqual(reader.katakana(for: String(pair[0])), String(pair[1]), String(pair[0]))
        }
    }

    func testFindsEnglishWords() {
        XCTAssertEqual(englishWords(in: "Next.jsのServer Components 2つ"), ["Next", "js", "Server", "Components"])
        XCTAssertEqual(splitBetweenEnglishWords("React Server Componentsと Next 15"), ["React", "Server", "Componentsと Next 15"])
        XCTAssertEqual(splitBetweenEnglishWords("日本語だけ"), ["日本語だけ"])
        XCTAssertEqual(splitBetweenEnglishWords(""), [""])
    }

    func testKnowsWordsReadLetterByLetter() {
        XCTAssertEqual(spelledOut("Zod"), "ズィイオオディイ")
        XCTAssertEqual(spelledOut("api"), spelledOut("API"))
    }

    func testLeavesAbbreviationsAlone() throws {
        let reader = try XCTUnwrap(EnglishReader.shared)
        XCTAssertNil(reader.sound(of: "API"))
        XCTAssertNil(reader.sound(of: "X"))
        let split = try XCTUnwrap(reader.sound(of: "TypeScript"))
        XCTAssertEqual(split.katakana, reader.katakana(for: "Type") + reader.katakana(for: "Script"))
        XCTAssertEqual(reader.sound(of: "iPhone")?.katakana, "アイ" + reader.katakana(for: "Phone"))
    }

    func testAccentFallsOnTheThirdSoundFromTheEnd() {
        XCTAssertEqual(accent(of: "コンポーネント"), 5)
        XCTAssertEqual(accent(of: "サーバー"), 1, "後ろから3つ目が伸ばす音なので、1つ前")
        XCTAssertEqual(accent(of: "ライブラリ"), 3)
        XCTAssertEqual(accent(of: "ゾッド"), 1)
        XCTAssertEqual(accent(of: "リアクト"), 2)
        XCTAssertEqual(accent(of: "ア"), 1)
    }
}
