import DubKit
import UIKit
import XCTest
@testable import KoekaePhone

final class AppTests: XCTestCase {
    func testKeepsTheKeyInTheKeychain() throws {
        DeepLKey.service = "vv-deepl-test"
        defer { DeepLKey.service = "vv-deepl" }
        DeepLKey.delete()
        XCTAssertNil(DeepLKey.read())
        try DeepLKey.keep("first:fx")
        try DeepLKey.keep("second:fx")
        XCTAssertEqual(DeepLKey.read(), "second:fx")
        DeepLKey.delete()
        XCTAssertNil(DeepLKey.read())
    }

    func testReadsWhenTheAppExpires() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let list = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": date, "Name": "試験"], format: .xml, options: 0)
        XCTAssertEqual(Expiry.limit(in: Data([0x30, 0x82, 0xFF]) + list + Data([0x00, 0xA0])), date)
        XCTAssertNil(Expiry.limit(in: Data("証明書ではない".utf8)))
    }

    /// コピー元のアプリによって、文字として入っていることも、URLとして入っていることもある
    @MainActor func testReadsCopiedLinks() async {
        let board = UIPasteboard.general
        board.string = "Reactの新しい機能 https://youtu.be/abcdefghijk?si=xyz"
        let sentence = await VideoLink.first(in: board.itemProviders)
        XCTAssertEqual(sentence?.id, "abcdefghijk")
        board.string = "https://youtu.be/abcdefghijk?si=xyz"
        let text = await VideoLink.first(in: board.itemProviders)
        XCTAssertEqual(text?.id, "abcdefghijk")
        board.url = URL(string: "https://www.youtube.com/watch?v=abcdefghijk")
        let url = await VideoLink.first(in: board.itemProviders)
        XCTAssertEqual(url?.id, "abcdefghijk")
    }
}
