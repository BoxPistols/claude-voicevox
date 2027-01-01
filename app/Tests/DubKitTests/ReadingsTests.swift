import XCTest
@testable import DubKit

final class ReadingsTests: XCTestCase {
    func testReplacesWholeWordsOnly() {
        let readings = Readings()
        XCTAssertEqual(readings.apply(to: "npmとpnpmでnginxのcacheを消す"), "エヌピーエムとピーエヌピーエムでエンジンエックスのキャッシュを消す")
        XCTAssertEqual(readings.apply(to: "restaurantとcachedとNULLABLE"), "restaurantとcachedとNULLABLE")
        XCTAssertEqual(readings.apply(to: "Nullとnull"), "ヌルとヌル")
    }

    func testSuffixesAndUnits() {
        XCTAssertEqual(Readings().apply(to: "Next.jsとpackage.jsonと.env、10ms"), "Nextジェイエスとpackageドットジェイソンとドットエンブ、10ミリ秒")
        XCTAssertEqual(Readings().apply(to: "itemsとformsは3つ"), "itemsとformsは3つ")
        XCTAssertEqual(Readings().apply(to: "C#とF#"), "シーシャープとF#")
    }

    func testOwnReadingsWin() {
        let readings = Readings(custom: ["RAG": "アールエージー", "里石": "さといし", "$1": "円"])
        XCTAssertEqual(readings.apply(to: "ragと里石と$1"), "アールエージーとさといしと円")
    }

    func testOwnReadingsWinOverStandardWordsAndSuffixes() {
        XCTAssertEqual(Readings(custom: ["NPM": "えぬぴーえむ"]).apply(to: "npmとpnpm"), "えぬぴーえむとピーエヌピーエム")
        XCTAssertEqual(Readings(custom: ["Next.js": "ネクスト"]).apply(to: "next.jsとNode.js"), "ネクストとNodeジェイエス")
        XCTAssertEqual(Readings(custom: ["package.json": "パッケージ"]).apply(to: "package.jsonとa.json"), "パッケージとaドットジェイソン")
        XCTAssertEqual(Readings(custom: [".env": "環境変数のファイル", "ms": "エムエス"]).apply(to: ".envとms"), "環境変数のファイルとエムエス")
    }

    func testVoiceNamesAndPitch() {
        XCTAssertEqual(Voice.standard.credit, "VOICEVOX:里石ユカ（つぼみ）", "規約で決められた表記")
        XCTAssertEqual(Voice(engine: .voicevox, styleID: 3, speaker: "ずんだもん", style: "ノーマル").credit, "VOICEVOX:ずんだもん")
        XCTAssertEqual(Voice.standard.pitch, 221)
        XCTAssertEqual(Voice(engine: .voicevox, styleID: 3, speaker: "ずんだもん", style: "ノーマル").pitch, 401)
        XCTAssertNil(Voice(engine: .aivis, styleID: 3, speaker: "x", style: "ノーマル").pitch)
    }

    func testVoicesAreListedFromTheLowest() {
        let voices = [(3, "ずんだもん"), (11, "玄野武宏"), (13, "青山龍星"), (126, "里石ユカ"), (22, "ささやく声")]
            .map { Voice(engine: .voicevox, styleID: $0.0, speaker: $0.1, style: "ノーマル") }
        XCTAssertEqual(VoiceGroup.byPitch(voices).map { [$0.id] + $0.voices.map(\.speaker) },
                       [["低い声", "青山龍星", "玄野武宏"], ["中くらいの声", "里石ユカ"], ["高い声", "ずんだもん"], ["高さを測っていない声", "ささやく声"]])
    }
}
