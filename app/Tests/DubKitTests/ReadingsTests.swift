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

    func testVoiceNamesAndPitch() {
        XCTAssertEqual(Voice.standard.credit, "VOICEVOX:里石ユカ（つぼみ）")
        XCTAssertEqual(Voice.standard.pitch, 221)
        XCTAssertEqual(Voice(engine: .voicevox, styleID: 3, speaker: "ずんだもん", style: "ノーマル").pitch, 401)
        XCTAssertNil(Voice(engine: .aivis, styleID: 3, speaker: "x", style: "ノーマル").pitch)
    }
}
