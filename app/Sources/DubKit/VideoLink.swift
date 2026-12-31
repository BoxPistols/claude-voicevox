import Foundation

/// 動画のURL。共有メニューのURLやショート動画も、ふつうの再生ページに直す。
public struct VideoLink: Equatable, Sendable {
    public let id: String
    /// 途中から始めるときの秒数
    public let start: Int?

    public init?(_ text: String) {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host?.lowercased() else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        var id: String?
        if host == "youtu.be" {
            id = path.first
        } else if VideoLink.isYouTube(host: host) {
            if path.first == "watch" {
                id = query["v"]
            } else if path.count >= 2, ["shorts", "live", "embed"].contains(path[0]) {
                id = path[1]
            }
        }
        guard let id, VideoLink.isID(id) else { return nil }
        self.id = id
        self.start = VideoLink.seconds(query["t"] ?? query["start"] ?? "")
    }

    public var url: URL {
        var parts = URLComponents(string: "https://www.youtube.com/watch")!
        parts.queryItems = [URLQueryItem(name: "v", value: id)]
        if let start { parts.queryItems!.append(URLQueryItem(name: "t", value: "\(start)s")) }
        return parts.url!
    }

    /// 声替えで開くためのURL。ブックマーク、共有、ショートカットから、動画を渡すのに使う
    public var appLink: URL { URL(string: "koekae:" + url.absoluteString)! }

    public init?(appLink: URL) {
        let text = String(appLink.absoluteString.dropFirst("koekae:".count))
        guard let link = VideoLink(text.removingPercentEncoding ?? "") ?? VideoLink(text) else { return nil }
        self = link
    }

    public static func isID(_ text: String) -> Bool {
        text.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    }

    public static func isYouTube(host: String) -> Bool {
        host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    /// 「90」「90s」「1h2m3s」を秒にする。
    static func seconds(_ text: String) -> Int? {
        if let plain = Int(text) { return plain > 0 ? plain : nil }
        var total = 0, digits = ""
        for c in text {
            if c.isASCII, c.isNumber {
                digits.append(c)
            } else if let unit = ["h": 3600, "m": 60, "s": 1][c], let n = Int(digits), n < 1_000_000 {
                total += n * unit
                digits = ""
            } else {
                return nil
            }
        }
        return total > 0 && digits.isEmpty ? total : nil
    }
}

/// 入力欄の文字から、開くページを決める。URLならその動画を、それ以外は検索結果を開く。
public func destination(for text: String) -> URL? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    if let link = VideoLink(text) { return link.url }
    if let url = URL(string: text), let host = url.host?.lowercased(), url.scheme == "https",
       VideoLink.isYouTube(host: host) { return url }
    if text.range(of: "^[a-z]+://", options: [.regularExpression, .caseInsensitive]) != nil { return nil }
    var parts = URLComponents(string: "https://www.youtube.com/results")!
    parts.queryItems = [URLQueryItem(name: "search_query", value: text)]
    return parts.url
}
