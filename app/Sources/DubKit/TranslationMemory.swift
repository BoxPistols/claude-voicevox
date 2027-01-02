import Foundation

/// 1本の動画の訳を保存しておく。見直すときに、DeepLの文字数を使わずに済む。
public actor TranslationMemory {
    private struct File: Codable {
        /// 訳し方の指示。変わったら、前の訳は使わない
        var style: String
        /// 元の文章 → 訳
        var texts: [String: String]
    }

    private let url: URL
    private var texts: [String: String] = [:]

    public init(videoID: String, folder: URL) {
        url = folder.appendingPathComponent("\(videoID).json")
        if let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data),
           file.style == DeepL.version {
            texts = file.texts
        }
    }

    public func translation(of source: String, by translate: () async throws -> String) async throws -> String {
        if let text = texts[source] { return text }
        let text = try await translate()
        texts[source] = text
        // 保存できなくても、今の再生には差し支えない
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(File(style: DeepL.version, texts: texts)).write(to: url, options: .atomic)
        return text
    }
}
