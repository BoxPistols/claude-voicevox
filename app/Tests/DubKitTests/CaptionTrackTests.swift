import XCTest
@testable import DubKit

final class CaptionTrackTests: XCTestCase {
    private func track(_ id: String) -> CaptionTrack {
        CaptionTrack(id: id, language: String(id.split(separator: ".").last!), isAutomatic: id.hasPrefix("a."))
    }
    private func pick(_ ids: String, original: String? = nil, deepL: Bool = true) -> String? {
        chooseCaption(from: ids.split(separator: " ").map { track(String($0)) }, original: original, canTranslate: deepL)
            .map { "\($0.track.id) \($0.route)" }
    }

    func testJapaneseVideo() {
        XCTAssertEqual(pick("a.ja"), "a.ja japanese")
        XCTAssertEqual(pick("a.ja .ja"), ".ja japanese")
        XCTAssertEqual(pick("a.ja .en"), "a.ja japanese")
        XCTAssertEqual(pick("a.ja a.en", original: "ja"), "a.ja japanese")
    }

    func testForeignVideo() {
        XCTAssertEqual(pick("a.en"), "a.en deepL")
        XCTAssertEqual(pick("a.en", deepL: false), "a.en youTubeTranslation")
        XCTAssertEqual(pick("a.en .en-US"), ".en-US deepL")
        XCTAssertEqual(pick("a.en .ja"), ".ja japanese")
        XCTAssertEqual(pick("a.de .fr .de", original: "de-DE"), ".de deepL")
        XCTAssertEqual(pick("a.de .fr", original: "de"), "a.de deepL")
        XCTAssertEqual(pick(".fr .en a.ko a.de"), ".en deepL")
        XCTAssertNil(pick(""))
    }

    func testAutomaticDubbingIsNotReadAgain() {
        // 英語の動画にYouTubeが日本語の吹き替えを付けた場合。吹き替えの字幕ではなく英語から訳す
        XCTAssertEqual(pick("a.ja a.en", original: "en-US"), "a.en deepL")
    }

    func testLabels() {
        let choice = chooseCaption(from: [track("a.en")], original: nil, canTranslate: true)!
        XCTAssertEqual(choice.label, "自動字幕（英語）をDeepLで翻訳")
    }
}

final class VideoLinkTests: XCTestCase {
    func testUnderstandsEveryKindOfAddress() {
        for text in ["https://www.youtube.com/watch?v=abcdefghijk", " https://youtu.be/abcdefghijk?si=x\n",
                     "https://m.youtube.com/watch?app=m&v=abcdefghijk&list=PL1", "https://youtube.com/shorts/abcdefghijk",
                     "https://www.youtube.com/live/abcdefghijk?feature=share"] {
            XCTAssertEqual(VideoLink(text)?.url.absoluteString, "https://www.youtube.com/watch?v=abcdefghijk", text)
        }
        for text in ["https://example.com/watch?v=abcdefghijk", "https://youtube.com.evil.test/watch?v=abcdefghijk",
                     "https://www.youtube.com/@channel", "abcdefghijk", "", "https://youtu.be/abc%22;x"] {
            XCTAssertNil(VideoLink(text), text)
        }
    }

    func testStartTime() {
        XCTAssertEqual(VideoLink("https://youtu.be/abcdefghijk?t=1h2m3s")?.start, 3723)
        XCTAssertEqual(VideoLink("https://youtu.be/abcdefghijk?t=90")?.url.absoluteString,
                       "https://www.youtube.com/watch?v=abcdefghijk&t=90s")
        XCTAssertNil(VideoLink("https://youtu.be/abcdefghijk?t=abc")?.start)
    }

    func testAddressFieldOpensVideoOrSearches() {
        XCTAssertEqual(destination(for: "https://youtu.be/abcdefghijk")?.absoluteString, "https://www.youtube.com/watch?v=abcdefghijk")
        XCTAssertEqual(destination(for: "https://www.youtube.com/@channel")?.absoluteString, "https://www.youtube.com/@channel")
        XCTAssertEqual(destination(for: "React 入門")?.absoluteString,
                       "https://www.youtube.com/results?search_query=React%20%E5%85%A5%E9%96%80")
        XCTAssertNil(destination(for: "https://example.com/"))
        XCTAssertNil(destination(for: "  "))
    }
}
