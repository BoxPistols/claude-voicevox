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
}
