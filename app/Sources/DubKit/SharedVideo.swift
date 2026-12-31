#if canImport(UniformTypeIdentifiers)
import Foundation
import UniformTypeIdentifiers

extension VideoLink {
    /// 共有や貼り付けで受け取ったものから、動画のURLを探す。アプリによって、URLのことも、題名を含む文章のこともある。
    public static func first(in providers: [NSItemProvider]) async -> VideoLink? {
        for provider in providers {
            for type in [UTType.url, .plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                let item = try? await provider.loadItem(forTypeIdentifier: type.identifier)
                let text = (item as? URL)?.absoluteString ?? item as? String ?? (item as? Data).map { String(decoding: $0, as: UTF8.self) }
                for word in (text ?? "").split(whereSeparator: \.isWhitespace) {
                    if let video = VideoLink(String(word)) { return video }
                }
            }
        }
        return nil
    }
}
#endif
