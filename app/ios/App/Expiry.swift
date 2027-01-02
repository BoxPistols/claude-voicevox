import Foundation

/// このアプリを開ける期限。無料のApple Accountで入れると、7日で切れる。
enum Expiry {
    /// 入れるときに付いた証明書に書いてある。シミュレーターには無い
    static let date: Date? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(limit(in:))

    /// 証明書は、署名のデータの中に設定の一覧 (plist) が入った形をしている
    static func limit(in certificate: Data) -> Date? {
        guard let start = certificate.range(of: Data("<?xml".utf8)), let end = certificate.range(of: Data("</plist>".utf8)),
              let values = try? PropertyListSerialization.propertyList(from: certificate[start.lowerBound..<end.upperBound], format: nil)
        else { return nil }
        return (values as? [String: Any])?["ExpirationDate"] as? Date
    }

    static var text: String? { date?.formatted(.dateTime.month().day().hour().minute()) }

    /// 残りが2日を切ったときの知らせ
    static var notice: String? {
        guard let date, let text, date.timeIntervalSinceNow < 2 * 86_400 else { return nil }
        return "\(text)を過ぎると開けなくなります。Macで入れ直してください"
    }
}
