import Foundation

/// 動画に付いている字幕の1種類。
public struct CaptionTrack: Codable, Equatable, Sendable {
    /// YouTubeでの識別子。「.ja」は投稿者の字幕、「a.ja」は自動字幕
    public var id: String
    public var language: String
    public var isAutomatic: Bool

    public init(id: String, language: String, isAutomatic: Bool) {
        self.id = id
        self.language = language
        self.isAutomatic = isAutomatic
    }
}

/// どの字幕を、どう日本語にするか。
public struct CaptionChoice: Equatable, Sendable {
    public enum Route: Equatable, Sendable {
        case japanese           // そのまま読む
        case deepL              // 元の言語の字幕をDeepLで訳す
        case youTubeTranslation // YouTubeの自動翻訳を使う
    }
    public var track: CaptionTrack
    public var route: Route

    public var label: String {
        let kind = track.isAutomatic ? "自動字幕" : "投稿者の字幕"
        switch route {
        case .japanese: return kind
        case .deepL: return "\(kind)（\(languageName(track.language))）をDeepLで翻訳"
        case .youTubeTranslation: return "\(kind)（\(languageName(track.language))）をYouTubeが自動翻訳"
        }
    }
}

/// 投稿者の日本語字幕 → 日本語の自動字幕 → 元の言語の字幕を訳す、の順に選ぶ。
///
/// 自動吹き替えの動画には、吹き替え音声から作られた日本語の自動字幕も付く。
/// 直訳の読み直しになるため、元の言語が日本語以外と分かっていれば使わない。
public func chooseCaption(from tracks: [CaptionTrack], original: String?, canTranslate: Bool) -> CaptionChoice? {
    func isJapanese(_ code: String) -> Bool { base(code) == "ja" }
    if let track = tracks.first(where: { !$0.isAutomatic && isJapanese($0.language) }) {
        return CaptionChoice(track: track, route: .japanese)
    }
    let automatic = tracks.filter(\.isAutomatic)
    let original = original ?? (automatic.count == 1 ? automatic[0].language : nil)
    if original.map(isJapanese) ?? true, let track = automatic.first(where: { isJapanese($0.language) }) {
        return CaptionChoice(track: track, route: .japanese)
    }
    let foreign = tracks.filter { !isJapanese($0.language) }
    // 元の言語 → 英語 → そのほか。同じ言語なら、自動字幕より投稿者の字幕を使う
    let groups = [foreign.filter { t in original.map { base($0) == base(t.language) } ?? false },
                  foreign.filter { base($0.language) == "en" }, foreign]
    for group in groups {
        if let track = group.first(where: { !$0.isAutomatic }) ?? group.first {
            return CaptionChoice(track: track, route: canTranslate ? .deepL : .youTubeTranslation)
        }
    }
    return nil
}

private func base(_ code: String) -> String {
    String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
}

func languageName(_ code: String) -> String {
    Locale(identifier: "ja_JP").localizedString(forLanguageCode: base(code)) ?? code
}
