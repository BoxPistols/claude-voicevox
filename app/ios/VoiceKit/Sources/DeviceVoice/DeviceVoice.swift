import DubKit
import Foundation

/// アプリの中で声を作る。ほかのアプリも通信も使わない。
public actor DeviceVoice: VoiceMaker {
    private let folder: URL
    private var core: Core?

    /// folderは、声のデータを置いてある場所
    public init(folder: URL) { self.folder = folder }

    /// 読みを調べる辞書。アプリと一緒に入っている
    static let dictionary = Bundle.module.url(forResource: "Dictionary", withExtension: nil)
        .flatMap { FileManager.default.fileExists(atPath: $0.appendingPathComponent("sys.dic").path) ? $0 : nil }

    // MARK: 使える状態か

    private nonisolated var packs: [VoicePack] { VoicePack.all.filter { $0.isStored(in: folder) } }

    public nonisolated func isRunning() async -> Bool { DeviceVoice.dictionary != nil && !packs.isEmpty }
    public nonisolated func voices() async -> [Voice] { packs.flatMap(\.voices) }

    public nonisolated var notRunning: Problem {
        DeviceVoice.dictionary == nil ? Problem("読みの辞書が入っていません。app/ios/install.shで入れ直してください")
            : Problem("声のデータがまだありません", .chooseVoice)
    }

    public nonisolated func missing(_ voice: Voice) -> Problem {
        Problem("「\(voice.name)」のデータがまだありません", .chooseVoice)
    }

    // MARK: 声

    public func warmUp(_ voice: Voice) { _ = try? prepare(voice) }

    public func speak(_ text: String, voice: Voice, speed: Double, tuning: Tuning) throws -> Data {
        try Task.checkCancellation() // 順番を待つ間に、要らなくなっていることがある
        let core = try prepare(voice)
        do {
            return try core.speak(text, style: voice.styleID, speed: speed, tuning: tuning)
        } catch is Core.Failure {
            throw Unreadable(Problem("「\(voice.name)」で声を作れません。別の声を選んでください", .chooseVoice))
        }
    }

    /// 声のデータをメモリーから下ろす。次に読むときに、また読み込む。
    public func rest() { core?.unload() }

    private func prepare(_ voice: Voice) throws -> Core {
        guard let dictionary = DeviceVoice.dictionary else { throw notRunning }
        guard let pack = VoicePack.containing(voice), pack.isStored(in: folder) else { throw missing(voice) }
        let core = try self.core ?? Core(dictionary: dictionary)
        self.core = core
        do {
            try core.load(pack.file(in: folder))
        } catch {
            throw Problem("「\(voice.name)」のデータを読み込めません。設定で消してから、もう一度取得してください", .chooseVoice)
        }
        return core
    }
}
