import DubKit
import Foundation
import Security

/// DeepLのAPIキー。このiPhoneのキーチェーンに置き、ほかの端末へは移さない。
enum DeepLKey {
    /// キーチェーンでの名前。試験では、登録してあるキーに触れないように変える
    static var service = "vv-deepl"
    private static var place: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service] }

    static func read() -> String? {
        var found: CFTypeRef?
        let query = place.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// 使えるキーかを確かめてから登録する。
    static func save(_ text: String) async throws { try keep(await DeepL.checkedKey(text)) }

    static func keep(_ key: String) throws {
        delete()
        let item = place.merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Problem("キーチェーンに保存できませんでした") }
    }

    static func delete() { SecItemDelete(place as CFDictionary) }
}
