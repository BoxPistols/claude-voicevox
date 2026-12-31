#if canImport(Darwin)
import Foundation

extension VideoLink {
    /// 共有や貼り付けで受け取ったものから、動画のURLを探す。アプリによって、URLのことも、題名を含む文章のこともある。
    public static func first(in providers: [NSItemProvider]) async -> VideoLink? {
        for provider in providers {
            if let url = await provider.load(URL.self), let video = VideoLink(url.absoluteString) { return video }
            for word in (await provider.load(String.self) ?? "").split(whereSeparator: \.isWhitespace) {
                if let video = VideoLink(String(word)) { return video }
            }
        }
        return nil
    }
}

private extension NSItemProvider {
    /// 届く形はアプリによって違う。URLや文字への直し方は、端末の仕組みに任せる
    func load<Value: _ObjectiveCBridgeable>(_ type: Value.Type) async -> Value? where Value._ObjectiveCType: NSItemProviderReading {
        guard canLoadObject(ofClass: type) else { return nil }
        return await withCheckedContinuation { done in
            let types = registeredTypeIdentifiers // 確認中だけ
            _ = loadObject(ofClass: type) { value, error in
                NSLog("確認: 受け取り %@ %@ → %@", "\(types)", "\(type)", value.map { "\($0)" } ?? "\(String(describing: error))") // 確認中だけ
                done.resume(returning: value)
            }
        }
    }
}
#endif
