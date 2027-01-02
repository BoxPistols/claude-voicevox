import XCTest
@testable import DubKit

final class ScriptTests: XCTestCase {
    private func texts(_ cues: [Cue]) -> [String] { japaneseScript(from: cues).flatMap { $0.lines ?? [] }.map(\.text) }

    func testSplitsByPunctuationPauseAndEnding() {
        let cues = [Cue("これは一文目。次は", 0, 1), Cue("二文目です", 1, 2), Cue("三文目", 2, 3), Cue("四文目", 5, 6)]
        XCTAssertEqual(texts(cues), ["これは一文目。", "次は二文目です", "三文目", "四文目"])
    }

    func testDoesNotSplitWhenTheSentenceContinues() {
        XCTAssertEqual(texts([Cue("便利です", 0, 1), Cue("が、注意も必要です", 1, 2), Cue("よね", 2, 3), Cue("次に設定です", 3, 4)]),
                       ["便利ですが、注意も必要ですよね", "次に設定です"])
        XCTAssertEqual(texts([Cue("終わります", 0, 1), Cue("しかし続きます", 1, 2)]), ["終わります", "しかし続きます"])
        XCTAssertEqual(texts([Cue("以上です", 0, 1), Cue("ということで次です", 1, 2)]), ["以上です", "ということで次です"])
    }

    func testKeepsNamesAndNumbersWithPeriods() {
        XCTAssertEqual(texts([Cue("Next.jsの16.2が出ました。Node.jsも同じです。", 0, 1)]), ["Next.jsの16.2が出ました。", "Node.jsも同じです。"])
    }

    func testLongTextLosesNothing() {
        let text = String(repeating: "あ", count: 300) + "、" + String(repeating: "い", count: 50)
        let result = texts([Cue(text, 0, 10)])
        XCTAssertTrue(result.allSatisfy { $0.count <= 120 })
        XCTAssertEqual(result.joined(), text)
    }

    func testLineKeepsItsPlaceInTheVideo() {
        let lines = japaneseScript(from: [Cue("あいうえ。かきくけ。", 10, 20)]).flatMap { $0.lines! }
        XCTAssertEqual(lines.map(\.start), [10, 15])
        XCTAssertEqual(lines.map(\.end), [15, 20])
    }

    func testRemovesNoiseAndSpeakerNames() {
        XCTAssertEqual(clean(Cue("[音楽] ずんだもん：こんにちは\n今日は ♪", 0, 1)).text, "こんにちは今日は")
        XCTAssertEqual(clean(Cue("結論：速い https://example.com/a?b=c です", 0, 1)).text, "結論：速い リンク です")
        XCTAssertEqual(clean(Cue(">> Hello\nworld [Music]", 0, 1)).text, "Hello world")
        XCTAssertEqual(texts([Cue("[音楽]", 0, 1), Cue("。", 1, 2)]), [])
        XCTAssertEqual(clean(Cue("Right. >> I think so\n>> 3 things[Music] (applause)", 0, 1)).text, "Right. I think so 3 things")
    }

    func testKeepsBracketsAndArrowsInCode() {
        for code in ["items[0]を見る", "配列の[1, 2]です", "foo[key]とa[i][j]", "x >> 1 と x >>> 2"] {
            XCTAssertEqual(clean(Cue(code, 0, 1)).text, code)
        }
    }

    func testWordsStayApartInLanguagesThatUseSpaces() {
        func source(_ texts: String...) -> String? {
            foreignScript(from: texts.enumerated().map { Cue($1, Double($0), Double($0) + 1) }).first?.source
        }
        XCTAssertEqual(source("Hello", "world"), "Hello world")
        XCTAssertEqual(source("오늘은 새로운", "기능을 봅니다"), "오늘은 새로운 기능을 봅니다")
        XCTAssertEqual(source("Сегодня", "посмотрим"), "Сегодня посмотрим")
        XCTAssertEqual(source("Hôm nay chúng", "ta xem"), "Hôm nay chúng ta xem")
        XCTAssertEqual(source("这是新", "功能"), "这是新功能")
        XCTAssertEqual(source("วันนี้", "เรามาดู"), "วันนี้เรามาดู")
    }

    func testAutomaticCaptionsUseWordTimes() throws {
        // 自動字幕の実際の形。改行だけの行がはさまり、表示時間は次の行と重なる
        let json = """
        {"events":[
          {"tStartMs":0,"dDurationMs":9000,"id":1,"wpWinPosId":1,"wsWinStyleId":1},
          {"tStartMs":1000,"dDurationMs":5000,"wWinId":1,"segs":[{"utf8":"今日は","acAsrConf":0},{"utf8":"React","tOffsetMs":500},{"utf8":"の話です","tOffsetMs":1000}]},
          {"tStartMs":3000,"dDurationMs":3000,"wWinId":1,"aAppend":1,"segs":[{"utf8":"\\n"}]},
          {"tStartMs":3500,"dDurationMs":4000,"wWinId":1,"segs":[{"utf8":"まず"},{"utf8":"用意します","tOffsetMs":600}]}
        ]}
        """
        let cues = try parseCaptions(json3: Data(json.utf8))
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].words.map(\.start), [1, 1.5, 2])
        XCTAssertEqual(cues[0].words.last!.end, 3.4, accuracy: 0.001)
        let lines = japaneseScript(from: cues).flatMap { $0.lines! }
        XCTAssertEqual(lines.map(\.text), ["今日はReactの話です", "まず用意します"])
        XCTAssertEqual(lines.map(\.start), [1, 3.5])
        XCTAssertThrowsError(try parseCaptions(json3: Data()))
    }

    func testSegmentsWithoutTimesAreReadAsOne() throws {
        let json = #"{"events":[{"tStartMs":1000,"dDurationMs":3000,"segs":[{"utf8":"最初の行と\n"},{"utf8":"次の行です"}]}]}"#
        XCTAssertEqual(try parseCaptions(json3: Data(json.utf8)), [Cue("最初の行と\n次の行です", 1, 4)])
    }

    func testCaptionLeftOnScreenIsNotTakenAsSpeech() throws {
        let json = #"{"events":[{"tStartMs":0,"dDurationMs":20000,"segs":[{"utf8":"実行します"}]},{"tStartMs":20000,"dDurationMs":2000,"segs":[{"utf8":"できました"}]}]}"#
        let lines = japaneseScript(from: try parseCaptions(json3: Data(json.utf8))).flatMap { $0.lines! }
        XCTAssertEqual(lines.map(\.text), ["実行します", "できました"])
        XCTAssertLessThan(lines[0].end, 3)
    }

    func testForeignPassagesKeepEveryWord() {
        let cues = (0..<100).map { Cue("This is sentence \($0).", Double($0), Double($0) + 1) }
        let passages = foreignScript(from: cues)
        XCTAssertGreaterThan(passages.count, 3)
        XCTAssertEqual(passages.map { $0.source! }.joined(separator: " "), (0..<100).map { "This is sentence \($0)." }.joined(separator: " "))
        XCTAssertTrue(passages.allSatisfy { $0.lines == nil && $0.end - $0.start < 30 })
        XCTAssertEqual(passages.map(\.id), Array(passages.indices))
    }

    func testForeignCaptionsWithoutPunctuationAreStillDivided() {
        let cues = (0..<200).map { Cue("some words without any period", Double($0), Double($0) + 1) }
        XCTAssertTrue(foreignScript(from: cues).allSatisfy { $0.source!.count < 560 })
    }

    func testTranslationIsSpreadOverThePassage() {
        let passage = Passage(id: 3, start: 100, end: 120, source: "…", lines: nil)
        let result = lines(ofTranslation: "これは最初です。次の文です。", in: passage)
        XCTAssertEqual(result.map(\.text), ["これは最初です。", "次の文です。"])
        XCTAssertEqual(result.map(\.id), [LineID(3, 0), LineID(3, 1)])
        XCTAssertEqual(result[0].start, 100)
        XCTAssertEqual(result[1].end, 120, accuracy: 0.001)
        XCTAssertEqual(result[1].start, 100 + 20 * 8 / 14, accuracy: 0.001)
    }
}
