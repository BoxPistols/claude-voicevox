import DubKit
import UIKit
import XCTest
@testable import KoekaePhone

final class AppTests: XCTestCase {
    func testKeepsTheKeyInTheKeychain() throws {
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
        await explain(board) // 確認中だけ
        let sentence = await VideoLink.first(in: board.itemProviders)
        XCTAssertEqual(sentence?.id, "abcdefghijk")
        board.string = "https://youtu.be/abcdefghijk?si=xyz"
        await explain(board) // 確認中だけ
        let text = await VideoLink.first(in: board.itemProviders)
        XCTAssertEqual(text?.id, "abcdefghijk")
        board.url = URL(string: "https://www.youtube.com/watch?v=abcdefghijk")
        await explain(board) // 確認中だけ
        let url = await VideoLink.first(in: board.itemProviders)
        XCTAssertEqual(url?.id, "abcdefghijk")
    }

    // 確認中だけ: 前の読み方で、なぜ読めなかったのか
    @MainActor private func explain(_ board: UIPasteboard) async {
        for provider in board.itemProviders {
            print("確認: 種類 \(provider.registeredTypeIdentifiers)")
            for type in ["public.url", "public.plain-text"] where provider.hasItemConformingToTypeIdentifier(type) {
                do {
                    let item = try await provider.loadItem(forTypeIdentifier: type)
                    print("確認: \(type) \(Swift.type(of: item)) \((item as? Data).map { String(decoding: $0, as: UTF8.self).debugDescription } ?? "\(item)")")
                } catch { print("確認: \(type) \(error)") }
            }
        }
    }
}
