import Combine
import DubKit
import Foundation
#if os(iOS)
import UIKit
#endif

/// 声のデータを配布元から取得して、置いておく。
@MainActor public final class VoiceStore: ObservableObject {
    @Published public private(set) var stored: Set<VoicePack.ID>
    /// 取得している途中のもの
    @Published public private(set) var downloads: [VoicePack.ID: URLSessionDownloadTask] = [:]
    /// 取得できなかった理由
    @Published public var problem: Problem?
    public let folder: URL
    private var waiting: [VoicePack.ID: Task<Bool, Never>] = [:]

    public init(folder: URL = .applicationSupportDirectory.appending(path: "voices")) {
        self.folder = folder
        stored = Set(VoicePack.all.filter { $0.isStored(in: folder) }.map(\.id))
    }

    /// 使っている容量
    public var bytes: Int { VoicePack.all.filter { stored.contains($0.id) }.map(\.bytes).reduce(0, +) }

    /// 取得する。使えるようになったらtrueを返す。
    public func download(_ pack: VoicePack) async -> Bool {
        if stored.contains(pack.id) { return true }
        let task = waiting[pack.id] ?? Task { await fetch(pack) }
        waiting[pack.id] = task
        return await task.value
    }

    public func cancel(_ pack: VoicePack) { downloads[pack.id]?.cancel() }

    public func remove(_ pack: VoicePack) {
        try? FileManager.default.removeItem(at: pack.file(in: folder))
        stored.remove(pack.id)
    }

    private func fetch(_ pack: VoicePack) async -> Bool {
        problem = nil
        #if os(iOS)
        let extraTime = ExtraTime()
        defer { extraTime.end() }
        #endif
        defer {
            downloads[pack.id] = nil
            waiting[pack.id] = nil
        }
        do {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                var request = URLRequest(url: pack.source)
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding") // 圧縮されると、進み具合が分からない
                let folder = folder
                let task = URLSession.shared.downloadTask(with: request) { file, response, error in
                    // 届いたファイルは、この処理を抜けると消える
                    done.resume(with: Result {
                        if let error { throw error }
                        try pack.keep(file, response, in: folder)
                    })
                }
                downloads[pack.id] = task
                task.resume()
            }
            stored.insert(pack.id)
            return true
        } catch URLError.cancelled {
            return false
        } catch {
            problem = Problem((error as? CocoaError)?.code == .fileWriteOutOfSpace ? "空き容量が足りず、声のデータを保存できませんでした"
                : "声のデータを取得できませんでした。通信の様子を確かめて、もう一度試してください", .retry)
            return false
        }
    }
}

#if os(iOS)
/// ほかのアプリに移っても、しばらくは続けるための時間。使い切ったときに返さないと、アプリごと止められる
@MainActor private final class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

private extension VoicePack {
    /// 最後まで届いているかを確かめてから、置き場所へ移す。
    func keep(_ file: URL?, _ response: URLResponse?, in folder: URL) throws {
        guard let file, (response as? HTTPURLResponse)?.statusCode == 200,
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == bytes else { throw URLError(.badServerResponse) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // いつでも取得し直せるので、iCloudのバックアップには含めない
        var values = URLResourceValues(), folder = folder
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let place = self.file(in: folder)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.moveItem(at: file, to: place)
    }
}
