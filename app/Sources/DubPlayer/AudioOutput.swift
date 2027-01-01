import AVFoundation
import Combine
import DubKit

/// 作った声を鳴らす。
@MainActor public final class AudioOutput: VoiceOutput {
    private var player: AVAudioPlayer?
    private var isPaused = false
    #if os(iOS)
    private var interruptions: AnyCancellable?
    #endif

    public init() {
        #if os(iOS)
        _ = AudioOutput.preparation // 最初の動画を開くまでに済むよう、すぐに始めておく
        interruptions = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.interrupted($0) }
        #endif
    }

    #if os(iOS)
    /// 音を出す準備。初めは何十秒もかかることがあり、その間は、音の設定を変えるだけでも待たされる。1度だけ、裏で行う
    private static let preparation: Task<Void, Never> = Task {
        await inBackground {
            let session = AVAudioSession.sharedInstance()
            // 消音スイッチが入っていても鳴らす。混ぜて鳴らす設定にしないと、動画のページの再生と止め合う
            try? session.setCategory(.playback, mode: .spokenAudio, options: .mixWithOthers)
            try? session.setActive(true)
        }
    }

    public func prepare() async { await AudioOutput.preparation.value }

    /// 着信などが終わったとき。iPhoneに止められた声は、pauseを呼ぶ前なら、自分で続きから鳴らす
    private func interrupted(_ notification: Notification) {
        let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        guard AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume),
              !isPaused, !hasFinished, let player, !player.isPlaying else { return }
        player.play()
    }
    #endif

    public func start(_ audio: Data) throws -> Double {
        let player = try AVAudioPlayer(data: audio)
        guard player.play() else { throw Problem("音を鳴らせません。\(AudioOutput.advice)", .retry) }
        self.player = player
        isPaused = false
        return player.duration
    }

    public func pause() {
        guard !hasFinished else { return }
        isPaused = true
        player?.pause()
    }

    public func resume() {
        guard isPaused else { return }
        isPaused = false
        player?.play()
    }

    public func stop() {
        player?.stop()
        player = nil
        isPaused = false
    }

    // 最後まで鳴ると、currentTimeは0に戻る
    public var position: Double {
        guard let player else { return 0 }
        return hasFinished ? player.duration : player.currentTime
    }

    public var hasFinished: Bool {
        guard !isPaused, let player else { return !isPaused }
        #if os(iOS)
        // 着信などで止められたときは、途中の位置が残る。読み終わったとはみなさない
        return !player.isPlaying && player.currentTime == 0
        #else
        return !player.isPlaying
        #endif
    }

    #if os(iOS)
    private static let advice = "通話や、ほかのアプリの音が終わってから試してください"
    #else
    private static let advice = "Macの音の出力先を確認してください"
    #endif
}

#if os(iOS)
/// 返事を待たされることのある処理を、画面の動きを止めずに行う。
public func inBackground<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
    await withCheckedContinuation { done in
        DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) }
    }
}
#endif
