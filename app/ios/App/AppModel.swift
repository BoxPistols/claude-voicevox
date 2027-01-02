import AVFoundation
import Combine
import DeviceVoice
import DubKit
import DubPlayer
import UIKit

/// 画面をまたいで使うもの。
@MainActor final class AppModel: ObservableObject {
    enum Sheet: Identifiable {
        case voice, script, address, settings, translation
        var id: Self { self }
    }

    @Published var sheet: Sheet?
    /// 声のデータがまだ無いときに出す、最初の画面
    @Published var isWelcoming: Bool
    /// コピーしてあるもの。URLらしければ、操作の欄に貼り付けるボタンを出す
    @Published var copied = Copied.nothing
    enum Copied { case nothing, link, notVideo }

    let stage: WebStage
    let store: VoiceStore
    let controller: DubController
    private let maker: DeviceVoice
    /// 選んだ声。データが届いてから、実際に切り替える
    private var wanted: UUID?
    private var wasPlaying = false
    private var watching: Set<AnyCancellable> = []

    init() {
        store = VoiceStore()
        maker = DeviceVoice(folder: store.folder)
        // 動作確認では、身代わりのページを指定して組み立てる
        let home = Bundle.main.object(forInfoDictionaryKey: "HomePage") as? String ?? ""
        stage = WebStage(home: URL(string: home) ?? URL(string: "https://m.youtube.com/")!)
        controller = DubController(stage: stage, maker: maker)
        isWelcoming = store.stored.isEmpty

        stage.openOutside = { UIApplication.shared.open($0) }
        controller.deepLKey = { await inBackground { DeepLKey.read() } }
        stage.openHome()
        controller.start()
        watch()
    }

    /// 「koekae:動画のURL」で呼ばれたとき。共有やショートカットから、動画をここで開ける
    func open(link: URL) {
        guard let video = VideoLink(appLink: link) else { return }
        open(video)
    }

    func open(_ video: VideoLink) {
        sheet = nil
        copied = .nothing
        controller.isOn = true
        stage.open(video)
    }

    // MARK: コピーしたURL

    /// ほかのアプリでURLをコピーして戻ってきたかを調べる。
    /// 中身を読むと許可を聞かれるので、利用者が貼り付けるまでは、URLらしいかどうかだけを見る
    private func lookForLink() async {
        let seen = "seenCopy", count = await inBackground { UIPasteboard.general.changeCount }
        guard count != UserDefaults.standard.integer(forKey: seen) else { return }
        UserDefaults.standard.set(count, forKey: seen)
        // コピー元によって、URLとして入っていることも、ただの文字として入っていることもある
        var isLink = await inBackground { UIPasteboard.general.hasURLs }
        if !isLink { isLink = (try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL]))?.isEmpty == false }
        copied = isLink ? .link : .nothing
    }

    func paste(_ providers: [NSItemProvider]) {
        Task {
            if let video = await VideoLink.first(in: providers) { open(video) } else { copied = .notVideo }
        }
    }

    // MARK: 声

    /// 声を選ぶ。速さは今のままにする。
    func choose(_ voice: Voice) {
        switchVoice(to: voice) { $0.voice = voice }
    }

    /// 保存した声に切り替える。
    func use(_ set: VoiceSet) { switchVoice(to: set.voice) { $0.use(set) } }

    /// データが無ければ、取得してから切り替える。
    private func switchVoice(to voice: Voice, _ apply: @escaping (DubController) -> Void) {
        guard let pack = VoicePack.containing(voice) else { return }
        // 同じ声でも話し方が違うことがあるので、声ではなく、選んだ操作ごとに見分ける
        let choice = UUID()
        wanted = choice
        Task {
            let isReady = await store.download(pack)
            if isReady { await controller.loadVoices() }
            guard wanted == choice else { return } // 待つ間に、別の声を選んだ
            wanted = nil
            guard isReady else { return }
            apply(controller)
            // 声のデータが無くて止まっていた動画を始める
            if case .failed(let problem) = controller.status, problem.remedy == .chooseVoice { controller.retry() }
        }
    }

    // MARK: iPhoneの都合で止めるとき

    private func watch() {
        let center = NotificationCenter.default
        center.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.interrupted($0) }.store(in: &watching)
        center.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.routeChanged($0) }.store(in: &watching)
        center.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.stage.reopenIfFailed() // 電波の届かない所で開けなかったページ
                Task { await self?.lookForLink() }
            }.store(in: &watching)
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.controller.setPlaying(false) }.store(in: &watching)
        center.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in Task { await self?.maker.rest() } }.store(in: &watching)
        // 最初の画面の後ろで、開けないまま待っていることがある
        $isWelcoming.filter { !$0 }.sink { [weak self] _ in self?.stage.reopenIfFailed() }.store(in: &watching)
        // 読んでいる間と、声のデータを取得している間は、画面が自動で消えないようにする
        controller.$status.combineLatest(store.$downloads).receive(on: DispatchQueue.main)
            .sink { [weak self] _, downloads in
                UIApplication.shared.isIdleTimerDisabled = self?.controller.isPlaying == true || !downloads.isEmpty
            }
            .store(in: &watching)
    }

    /// 着信やアラームの間は止める。
    private func interrupted(_ notification: Notification) {
        func value(_ key: String) -> UInt { notification.userInfo?[key] as? UInt ?? 0 }
        switch AVAudioSession.InterruptionType(rawValue: value(AVAudioSessionInterruptionTypeKey)) {
        case .began?:
            wasPlaying = controller.isPlaying
            controller.setPlaying(false)
        case .ended?:
            let options = AVAudioSession.InterruptionOptions(rawValue: value(AVAudioSessionInterruptionOptionKey))
            if wasPlaying, options.contains(.shouldResume) { controller.setPlaying(true) }
        default: break
        }
    }

    /// イヤホンが外れたら止める。
    private func routeChanged(_ notification: Notification) {
        let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
        if AVAudioSession.RouteChangeReason(rawValue: reason) == .oldDeviceUnavailable { controller.setPlaying(false) }
    }
}
