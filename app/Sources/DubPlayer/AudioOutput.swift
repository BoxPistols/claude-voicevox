import AVFoundation
import DubKit

/// 作った声を鳴らす。
@MainActor public final class AudioOutput: VoiceOutput {
    private var player: AVAudioPlayer?
    private var isPaused = false

    public init() {
        #if os(iOS)
        // 消音スイッチが入っていても、画面を消しても鳴らす
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        #endif
    }

    public func start(_ audio: Data) throws -> Double {
        let player = try AVAudioPlayer(data: audio)
        guard player.play() else { throw Problem("音を鳴らせません。Macの音の出力先を確認してください", .retry) }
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

    public var hasFinished: Bool { !isPaused && player?.isPlaying != true }
}
