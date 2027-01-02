#if os(iOS)
import UIKit
#else
import AppKit
#endif
import DubKit
#if canImport(StandIn)
import StandIn
#endif
import WebKit
import XCTest
@testable import DubPlayer

/// 音を出さずに、時間だけが進む声。
@MainActor private final class SilentOutput: VoiceOutput {
    private(set) var count = 0
    /// 音を出す準備が済んでいるか
    var isReady = true
    /// 準備が済む前に、待たれたか
    private(set) var isAwaited = false
    private var length = 0.0, played = 0.0, startedAt: Double?
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func prepare() async {
        isAwaited = !isReady
        while !isReady, !Task.isCancelled { try? await Task.sleep(nanoseconds: 20_000_000) }
    }
    func start(_ audio: Data) throws -> Double {
        length = Double(audio.count - 44) / 48_000
        played = 0
        startedAt = now
        count += 1
        return length
    }
    func pause() {
        played = position
        startedAt = nil
    }
    func resume() { if startedAt == nil, length > 0 { startedAt = now } }
    func stop() {
        length = 0
        startedAt = nil
    }
    var position: Double { min(length, played + (startedAt.map { now - $0 } ?? 0)) }
    var hasFinished: Bool { position >= length }
}

/// 本物のWebKitで、身代わりのページを相手に確かめる。iPhoneでも同じ試験を通す (ios/)
@MainActor final class PlayerTests: XCTestCase {
    private var server: StandIn!
    private var stage: WebStage!
    #if os(iOS)
    private var window: UIWindow!
    #else
    private var window: NSWindow!
    #endif
    private var output: SilentOutput!
    private var sample: SilentOutput!
    private var controller: DubController!
    private var folder: URL!
    private var deepLKey: String?
    /// 試験を同時に動かしても混ざらないよう、設定の置き場所を分ける
    private let suite = "koekae-tests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func setUp() async throws {
        server = try StandIn()
        stage = WebStage(home: server.address)
        #if os(iOS)
        window = UIWindow(windowScene: UIApplication.shared.connectedScenes.first as! UIWindowScene)
        window.rootViewController = UIViewController()
        window.rootViewController!.view = stage.webView
        window.isHidden = false
        #else
        window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 1000, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = stage.webView
        window.orderFrontRegardless()
        #endif
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        output = SilentOutput()
        sample = SilentOutput()
    }

    override func tearDown() async throws {
        controller?.isOn = false
        #if os(iOS)
        window.isHidden = true
        #else
        window.close()
        #endif
        // 残しておくと、後の試験の間もページが動画を流し続ける
        (controller, output, sample, stage, window) = (nil, nil, nil, nil, nil)
        server.stop()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeController(speed: Double = 2, engine: URL? = nil) {
        defaults.set(speed, forKey: "speed")
        defaults.set((engine ?? server.address).absoluteString, forKey: "voicevoxAddress")
        defaults.set("http://127.0.0.1:9", forKey: "aivisAddress")
        defaults.set(server.address.absoluteString, forKey: "deepLAddress")
        controller = DubController(stage: stage, output: output, sampleOutput: sample, defaults: defaults, cacheFolder: folder)
        controller.deepLKey = { [unowned self] in self.deepLKey }
        controller.start()
    }

    private func open(_ id: String) { stage.open(page("watch", id)) }
    private func page(_ path: String, _ id: String) -> URL {
        server.address.appending(path: path).appending(queryItems: [URLQueryItem(name: "v", value: id)])
    }

    /// 自動確認で使うiPhoneのシミュレーターは、ページを開くだけで10秒以上かかったり、機械ごと1分以上止まったりする。
    /// 長めに待ち、止まっていた間は数えない。早く済めばすぐ戻るので、うまくいく試験は遅くならない
    #if os(iOS)
    private static let patience = 4.0
    #else
    private static let patience = 1.0
    #endif

    private func wait(_ seconds: Double = 15, _ what: String = "", file: StaticString = #filePath, line: UInt = #line,
                      until done: () async throws -> Bool) async rethrows {
        let clock = ProcessInfo.processInfo
        var left = seconds * Self.patience, last = clock.systemUptime
        while true {
            if try await done() { return }
            if left <= 0 { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
            let now = clock.systemUptime
            left -= min(now - last, 1)
            last = now
        }
        let page = try? await script("""
            JSON.stringify({ address: location.href, visibility: document.visibilityState, time: video?.currentTime, paused: video?.paused,
                             ready: video?.readyState, error: video?.error?.message, muted: video?.muted, volume: video?.volume,
                             rate: video?.playbackRate, heard: window.heard })
            """)
        XCTFail("時間切れ: \(what) 状態=\(controller?.status as Any)\n\(page ?? "ページ無し")\n\(controller?.journal.text ?? "")", file: file, line: line)
    }

    private func script(_ code: String) async throws -> Any? {
        try await stage.webView.callAsyncJavaScript("const video = document.querySelector('video'); return \(code)", contentWorld: .page)
    }
    private func isMuted() async throws -> Bool { try await script("video.muted || video.volume < 0.001") as? Bool ?? false }

    /// 元の声が聞こえた時間を、5ミリ秒ごとに数える。アプリが様子を見に行かない間の漏れも分かる。
    /// ほかの窓に隠れたページの時計は、1秒ごとに間引かれる。間引かれないWorkerの時計で数える
    private static let listening = """
        new Worker(URL.createObjectURL(new Blob(['setInterval(() => postMessage(0), 5)']))).onmessage = () => {
          const video = document.querySelector('video')
          const isSilent = !video || video.paused || video.readyState < 3 || video.muted || video.volume < 0.001
          window.heard = (window.heard ?? 0) + (isSilent || document.querySelector('.ad-showing') ? 0 : 5)
        }
        """
    private func startListening() async throws { _ = try await script("(\(PlayerTests.listening), null)") }
    private func heardMilliseconds() async throws -> Int? { try await script("window.heard") as? Int }

    // MARK: ページの操作

    /// 開けなかったページは、つながるようになってから、同じページを開き直す
    func testOpensTheSamePageAgainAfterAFailure() async throws {
        let id = "broken\(UUID().uuidString)"
        open(id)
        await wait(30, "失敗を知らせる") { stage.loadingFailed }
        XCTAssertNotEqual(stage.loadingProblem, "")
        _ = try await URLSession.shared.data(from: page("repaired", id))
        stage.reopenIfFailed()
        await wait(30, "同じページが開く") { !stage.loadingFailed && stage.progress == nil && stage.address == page("watch", id) }
        let shown = try await script("location.href") as? String
        XCTAssertEqual(shown, page("watch", id).absoluteString)
    }

    func testReadsCaptionsOfTheVideo() async throws {
        open("dubbed00001")
        var video: Video?
        await wait { video = await stage.video(); return video != nil }
        XCTAssertEqual(video?.tracks.map(\.id), ["a.ja", "a.en"])
        XCTAssertEqual(video?.originalLanguage, "en")
        let english = await stage.captions(of: "dubbed00001", track: "a.en", translatedTo: nil)
        XCTAssertEqual(english?.status, 200)
        let cues = try parseCaptions(json3: Data((english?.text ?? "").utf8))
        XCTAssertEqual(cues.count, 8)
        XCTAssertGreaterThan(cues[0].words.count, 3)
        let japanese = await stage.captions(of: "dubbed00001", track: "a.en", translatedTo: "ja")
        XCTAssertTrue(japanese?.text.contains("今日は") == true)
        let isShown = try await script("document.getElementById('movie_player').isSubtitlesOn()") as? Bool
        XCTAssertEqual(isShown, false, "字幕の表示は元に戻す")
    }

    func testMovesThePlayerAndGivesItBack() async throws {
        open("japanese001")
        await wait(20, "再生が進む") { (await stage.state()?.time ?? 0) > 0.5 }
        await stage.takeOver()
        await stage.setRate(2)
        var muted = try await isMuted(), rate = try await script("video.playbackRate") as? Double
        XCTAssertTrue(muted)
        XCTAssertEqual(rate, 2)
        try await wait(20, "指定した速さで進む") {
            let before = await stage.state()?.time ?? 0, clock = Date()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let moved = (await stage.state()?.time ?? 0) - before
            return abs(moved / Date().timeIntervalSince(clock) - 2) < 0.3
        }
        await stage.seek(to: 20)
        await wait { (await stage.state()?.time ?? 0) >= 20 }
        var seeks = await stage.state()?.seeks
        XCTAssertEqual(seeks, 0)
        _ = try await script("video.currentTime = 5")
        await wait { (await stage.state()?.time ?? 99) < 8 }
        seeks = await stage.state()?.seeks
        XCTAssertEqual(seeks, 1, "利用者が動かした分は数える")
        // YouTubeは、動画ごとに音の大きさをそろえる
        _ = try await script("video.volume = 0.6")
        try await wait { try await isMuted() }
        await stage.release()
        let volume = try await script("video.muted ? 0 : video.volume") as? Double
        rate = try await script("video.playbackRate") as? Double
        #if os(iOS)
        XCTAssertEqual(volume, 1, "iPhoneでは、ページから大きさを変えられない")
        #else
        XCTAssertEqual(volume, 0.6)
        // 利用者が消していた音は、返した後も消しておく
        _ = try await script("video.muted = true")
        await stage.takeOver()
        await stage.release()
        muted = try await script("video.muted") as? Bool ?? false
        XCTAssertTrue(muted)
        #endif
        XCTAssertEqual(rate, 1)
        #if os(macOS)
        // 音量0の動画は、アプリが気付く前に切っても、0のまま返す
        _ = try await script("(video.muted = false, video.volume = 0, koekae.setOn(true), koekae.release(), koekae.setOn(false))")
        let quiet = try await script("video.volume") as? Double
        XCTAssertEqual(quiet, 0)
        #endif
    }

    func testStartsAVideoThatDoesNotPlayByItself() async throws {
        makeController()
        open("waiting0001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        XCTAssertEqual(controller.current, LineID(0, 0))
    }

    /// 初めて音を出すときは、準備に時間がかかる
    func testWaitsUntilTheSoundIsReady() async {
        output.isReady = false
        makeController(speed: 1)
        open("japanese001")
        await wait(20, "音の準備を待つ") { output.isAwaited }
        XCTAssertEqual(controller.status, .loading)
        XCTAssertEqual(output.count, 0)
        await stage.seek(to: 30) // 準備が長引いて、映像が先へ進んだ
        await wait(20, "映像が進む") { (await stage.state()?.time ?? 0) > 30 }
        output.isReady = true
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        XCTAssertEqual(controller.current, LineID(0, 0))
    }

    func testAdvertBeforeTheVideoIsLeftAlone() async throws {
        makeController(speed: 1)
        open("advert00001")
        try await wait { try await script("video !== null") as? Bool == true }
        try await startListening()
        try await wait(20, "広告が終わる") { try await script("window.advertWasMuted !== undefined") as? Bool == true }
        let muted = try await script("window.advertWasMuted") as? Bool
        XCTAssertEqual(muted, false, "広告の音は消さない")
        await wait(20, "広告の後に読む") { controller.status == .running(.speaking) }
        XCTAssertEqual(controller.current, LineID(0, 0))
        let heard = try await heardMilliseconds()
        XCTAssertEqual(heard, 0, "広告が終わった直後も、元の声は聞こえない")
    }

    func testAdvertKeepsItsSoundEvenWhilePreparing() async throws {
        open("japanese001")
        await wait(20, "再生が進む") { (await stage.state()?.time ?? 0) > 0.5 }
        await stage.takeOver()
        await stage.setRate(2)
        _ = try await script("document.getElementById('movie_player').classList.add('ad-showing')")
        var muted = try await isMuted()
        XCTAssertFalse(muted, "広告の音は消さない")
        _ = try await script("document.getElementById('movie_player').classList.remove('ad-showing')")
        muted = try await isMuted()
        XCTAssertTrue(muted, "広告が終わったら、すぐに消す")
    }

    func testOriginalVoiceDoesNotLeakIntoTheNextVideo() async throws {
        open("japanese001")
        await wait(20, "再生が進む") { (await stage.state()?.time ?? 0) > 0.5 }
        await stage.takeOver()
        try await startListening()
        _ = try await script("document.querySelector('nav a:nth-child(2)').click()")
        try await wait(20, "次の動画が進む") {
            try await script("document.title === 'Trying the new React compiler' && video.currentTime > 0.5") as? Bool == true
        }
        let heard = try await heardMilliseconds()
        XCTAssertEqual(heard, 0)
    }

    /// ページを読み込んだときは、アプリが動画に気付くまでに間がある
    func testOriginalVoiceDoesNotLeakBeforeTheAppNotices() async throws {
        stage.isOn = true
        stage.webView.configuration.userContentController.addUserScript(
            WKUserScript(source: PlayerTests.listening, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        for (id, title) in [("japanese001", "Reactの新しいコンパイラーを試す"), ("advert00001", "広告から始まる動画")] {
            open(id)
            await wait(20, "\(title)が進む") { // ページが替わる途中は、答えが返らないことがある
                (try? await script("document.title === '\(title)' && !document.querySelector('.ad-showing') && video.currentTime > 0.5")) as? Bool == true
            }
            let heard = try await heardMilliseconds()
            XCTAssertEqual(heard, 0, title)
        }
        var muted = try await script("window.advertWasMuted") as? Bool
        XCTAssertEqual(muted, false, "広告の音は消さない")
        // 読めない動画は、元の音に戻す。再生し直しても、また消すことはない
        await stage.release()
        _ = try await script("(video.pause(), video.play(), null)")
        try await wait(20, "音が聞こえる") { try await heardMilliseconds() ?? 0 > 200 }
        muted = try await isMuted()
        XCTAssertEqual(muted, false)
    }

    #if os(macOS)
    func testKeepsPlayingBehindOtherWindows() async throws {
        open("japanese001")
        await wait(20, "再生が進む") { (await stage.state()?.time ?? 0) > 0.5 }
        await stage.takeOver()
        _ = try await script("video.loop = true")
        window.orderOut(nil)
        // 「HIDDEN=600 swift test --filter testKeepsPlayingBehindOtherWindows」で、長く隠した場合を試せる
        for second in stride(from: 3, through: Int(ProcessInfo.processInfo.environment["HIDDEN"] ?? "3")!, by: 3) {
            let before = await stage.state()?.time ?? 0
            try await Task.sleep(nanoseconds: 3_000_000_000)
            let state = await stage.state(), moved = (state?.time ?? 0) - before
            XCTAssertEqual(state?.isPaused, false, "\(second)秒")
            XCTAssertGreaterThan(moved < 0 ? moved + 40 : moved, 2, "\(second)秒")
        }
    }
    #endif

    // MARK: 全体

    func testReadsAJapaneseVideoToTheEnd() async throws {
        makeController()
        await wait { controller.status == .waiting && !controller.voices.isEmpty }
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        let muted = try await isMuted()
        XCTAssertTrue(muted)
        XCTAssertEqual(controller.source, "自動字幕")
        XCTAssertEqual(controller.script.count, 8)
        XCTAssertEqual(controller.current, LineID(0, 0), "準備の間に進んでも、最初の文から読む")
        // 映像が、読んでいる文の場面からずれない
        var worst = 0.0
        await wait(40, "読み終わる") {
            if controller.status == .running(.speaking), let id = controller.current, let time = await stage.state()?.time {
                let line = controller.script[id.passage].lines![id.index]
                worst = max(worst, line.start - time, time - line.end)
            }
            return controller.status == .running(.finished)
        }
        XCTAssertEqual(output.count, 8)
        XCTAssertLessThan(worst, 1.5, "映像と声のずれ")
        let spoken = try await server.requests("/audio_query").compactMap { ($0["query"] as? [String: String])?["text"] }
        XCTAssertTrue(spoken.contains("まず、エヌピーエムでパッケージを追加します。"), "読み方を直してから渡す: \(spoken)")
    }

    #if os(macOS)
    func testKeepsReadingBehindOtherWindows() async throws {
        makeController()
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        window.orderOut(nil)
        await wait(40, "隠れたまま読み終わる") { controller.status == .running(.finished) }
        XCTAssertEqual(output.count, 8)
    }
    #endif

    func testTranslatesAForeignVideo() async throws {
        deepLKey = "secret:fx"
        makeController()
        open("dubbed00001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        XCTAssertEqual(controller.source, "自動字幕（英語）をDeepLで翻訳")
        XCTAssertEqual(controller.script.first?.lines?.first?.text, "今日は、Reactの新しいコンパイラーを紹介します。")
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(saved, ["dubbed00001.json"])
    }

    func testUsesYouTubeTranslationWithoutAKey() async throws {
        makeController()
        open("english0001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        XCTAssertEqual(controller.source, "自動字幕（英語）をYouTubeが自動翻訳")
        XCTAssertEqual(controller.script.first?.lines?.first?.text, "今日は、Reactの新しいコンパイラーを紹介します。")
    }

    func testTryingAgainMovesThePicture() async throws {
        deepLKey = "wrong:fx"
        makeController()
        open("dubbed00001")
        await wait(20, "訳せないと知らせる") { if case .failed = controller.status { return true } else { return false } }
        let state = await stage.state()
        XCTAssertEqual(state?.isPaused, true, "急に元の声を鳴らさない")
        deepLKey = "secret:fx"
        controller.retry()
        await wait(20, "止めた映像も動かして読む") { controller.status == .running(.speaking) }
    }

    func testLeavesVideosWithoutCaptionsAlone() async throws {
        makeController()
        open("nocaptions1")
        await wait { if case .failed = controller.status { return true } else { return false } }
        try await wait(5, "元の音に戻る") { try await !isMuted() }
        XCTAssertEqual(output.count, 0)
    }

    func testSampleTellsWhyThereIsNoSound() async throws {
        makeController(engine: URL(string: "http://127.0.0.1:9"))
        controller.playSample()
        await wait { controller.sampleProblem?.remedy == .openEngine(.voicevox) }
        controller.setAddress(server.address.absoluteString, of: .voicevox)
        controller.playSample()
        await wait { controller.sampleProblem == nil }
    }

    func testOnlyOneVoiceIsHeard() async throws {
        makeController(speed: 0.8)
        await wait { !controller.voices.isEmpty }
        controller.playSample()
        controller.playSample()
        await wait { sample.count > 0 }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(sample.count, 1, "続けて試すと、後のものだけを鳴らす")
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        XCTAssertTrue(sample.hasFinished, "動画を読む声に重ねない")
    }

    func testSampleProblemGoesAwayWhenAVideoIsRead() async throws {
        makeController(engine: URL(string: "http://127.0.0.1:9"))
        controller.playSample()
        await wait { controller.sampleProblem != nil }
        controller.setAddress(server.address.absoluteString, of: .voicevox)
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        XCTAssertNil(controller.sampleProblem)
    }

    func testAsksForAnotherVoiceWhenItIsMissing() async throws {
        let missing = Voice(engine: .voicevox, styleID: 999, speaker: "古い版に無い声", style: "ノーマル")
        defaults.set(try JSONEncoder().encode(missing), forKey: "voice")
        makeController()
        open("japanese001")
        await wait(20, "声が無いと知らせる") {
            if case .failed(let problem) = controller.status { return problem.remedy == .chooseVoice }
            return false
        }
        let muted = try await isMuted()
        XCTAssertFalse(muted, "元の音声に戻す")
        controller.voice = .standard
        await wait(20, "選び直した声で読む") { controller.status == .running(.speaking) }
    }

    func testGivesUpOnVideosThatCannotBePlayed() async throws {
        DubController.patience = 1
        defer { DubController.patience = 10 }
        makeController()
        open("restricted1")
        await wait { if case .failed = controller.status { return true } else { return false } }
        open("japanese001")
        await wait(20, "別の動画は読める") { controller.status == .running(.speaking) }
    }

    func testLeavesThePageAudibleWhenQuitting() async throws {
        makeController(speed: 1)
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        await controller.finish()
        try await Task.sleep(nanoseconds: 500_000_000)
        let muted = try await isMuted()
        XCTAssertFalse(muted)
    }

    func testSwitchingOffAndOn() async throws {
        makeController(speed: 1)
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        controller.isOn = false
        try await wait(5, "元の音に戻る") { try await !isMuted() }
        XCTAssertEqual(controller.status, .off)
        // 続けて切り替えても、元の音と声が重ならない
        controller.isOn = true
        controller.isOn = false
        controller.isOn = true
        await wait(20, "もう一度読む") { controller.status == .running(.speaking) }
        try await Task.sleep(nanoseconds: 500_000_000)
        let muted = try await isMuted()
        XCTAssertTrue(muted)
    }

    func testFollowsToTheNextVideoAndPastTheAdvert() async throws {
        makeController(speed: 1)
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        try await startListening()
        _ = try await script("document.querySelector('nav a:nth-child(5)').click()")
        try await wait(20, "広告が終わる") { try await script("window.advertWasMuted !== undefined") as? Bool == true }
        let muted = try await script("window.advertWasMuted") as? Bool
        XCTAssertEqual(muted, false, "広告の音は消さない")
        await wait(20, "広告の後に読む") { controller.title == "広告から始まる動画" && controller.status == .running(.speaking) }
        let heard = try await heardMilliseconds()
        XCTAssertEqual(heard, 0, "広告が終わった直後も、元の声は聞こえない")
        _ = try await script("history.back()")
        await wait(20, "戻った動画を読む") { controller.title == "Reactの新しいコンパイラーを試す" && controller.status == .running(.speaking) }
    }

    func testPictureMovesAfterGoingBackAndForth() async throws { try await goBackAndForth(plain: false) }
    func testPictureMovesAfterGoingBackAndForthWithPlainFiles() async throws { try await goBackAndForth(plain: true) }

    private func goBackAndForth(plain: Bool) async throws {
        makeController(speed: 1)
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        _ = try await script("window.plain = \(plain)")
        _ = try await script("document.querySelector('nav a:nth-child(3)').click()")
        for n in 0..<5 {
            let title = n % 2 == 0 ? "自動で吹き替えられた動画" : "Reactの新しいコンパイラーを試す"
            await wait(15, "\(n)回目の移動の後に、映像が進む") {
                let time = await stage.state()?.time ?? 0
                return controller.title == title && controller.status == .running(.speaking) && time > 1
            }
            _ = try await script(n % 2 == 0 ? "history.back()" : "history.forward()")
        }
    }

    func testStartsWhenTheEngineStarts() async throws {
        makeController(engine: URL(string: "http://127.0.0.1:9"))
        open("japanese001")
        await wait { controller.status == .failed(Problem("VOICEVOXが起動していません", .openEngine(.voicevox))) }
        controller.setAddress(server.address.absoluteString, of: .voicevox)
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
    }

    /// 接続先を変えた後に、前の接続先の答えが届いても、声の一覧は新しいほうのままにする
    func testLateAnswerFromTheFormerEngineIsDropped() async throws {
        makeController()
        controller.setAddress(server.address.appending(path: "slow").absoluteString, of: .voicevox)
        try await wait(5, "前の接続先に聞く") { try await !server.requests("/slow/speakers").isEmpty }
        controller.setAddress(server.address.absoluteString, of: .voicevox)
        await wait(5, "新しい一覧が届く") { controller.voices.count > 5 }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertGreaterThan(controller.voices.count, 5)
    }

    /// 読んでいる途中で接続先を変えたら、続きは新しい接続先で作る
    func testChangingTheEngineWhileReading() async throws {
        makeController(speed: 1)
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) }
        controller.setAddress(server.address.appending(path: "slow").absoluteString, of: .voicevox)
        try await wait(10, "新しい接続先で声を作る") { try await !server.requests("/slow/synthesis").isEmpty }
        let count = output.count
        await wait(10, "新しい接続先の声を鳴らす") { output.count > count && controller.status == .running(.speaking) }
    }

    func testChangingTheVoiceWhileReading() async throws {
        makeController(speed: 1)
        open("japanese001")
        await wait(20, "読み始める") { controller.status == .running(.speaking) && controller.voices.count > 5 }
        controller.voice = controller.voices.first { $0.speaker == "青山龍星" }!
        controller.speed = 1.5
        controller.tuning.pitch = -0.05
        let count = output.count
        await wait(10, "新しい声で読み直す") { output.count > count }
        let last = try await server.requests("/synthesis").last
        XCTAssertEqual((last?["query"] as? [String: String])?["speaker"], "13")
        XCTAssertEqual((last?["body"] as? [String: Any])?["speedScale"] as? Double, 1.5)
        XCTAssertEqual((last?["body"] as? [String: Any])?["pitchScale"] as? Double, -0.05)
        // 選んだ内容は、次に開いたときも残る
        let next = DubController(stage: stage, output: SilentOutput(), sampleOutput: SilentOutput(),
                                 defaults: defaults, cacheFolder: folder)
        XCTAssertEqual(next.voice.speaker, "青山龍星")
        XCTAssertEqual(next.speed, 1.5)
        XCTAssertEqual(next.tuning.pitch, -0.05)
    }

    /// 保存した声は、話し方と速さもまとめて切り替わる。次に開いたときも残る
    func testSwitchesBetweenSavedVoices() async throws {
        makeController(speed: 1)
        await wait(5, "声の一覧が届く") { controller.voices.count > 5 }
        XCTAssertNil(controller.currentSet)
        controller.save(as: "A")
        XCTAssertEqual(controller.currentSet, "A")
        let first = controller.voice
        controller.voice = controller.voices.first { $0.speaker == "青山龍星" }!
        controller.speed = 1.5
        controller.tuning.pitch = -0.05
        XCTAssertNil(controller.currentSet)
        controller.save(as: "B")
        controller.use(controller.sets["A"]!)
        XCTAssertEqual(controller.voice, first)
        XCTAssertEqual(controller.speed, 1)
        XCTAssertEqual(controller.currentSet, "A")
        // 同じ声で話し方だけが違うものも、別の名前で残せる
        controller.use(controller.sets["B"]!)
        controller.tuning = Tuning(pitch: 0.05, pause: 0.5)
        controller.save(as: "C")
        controller.use(controller.sets["B"]!)
        XCTAssertEqual(controller.tuning, Tuning(pitch: -0.05))
        XCTAssertEqual(controller.currentSet, "B")
        await wait(5, "切り替えた声で、短い文を読む") { sample.count > 0 }
        let last = try await server.requests("/synthesis").last
        XCTAssertEqual((last?["query"] as? [String: String])?["speaker"], "13")
        XCTAssertEqual((last?["body"] as? [String: Any])?["speedScale"] as? Double, 1.5)
        controller.forget("A")
        let next = DubController(stage: stage, output: SilentOutput(), sampleOutput: SilentOutput(),
                                 defaults: defaults, cacheFolder: folder)
        XCTAssertEqual(next.sets.keys.sorted(), ["B", "C"])
        XCTAssertEqual(next.currentSet, "B")
    }

    func testRealSound() async throws {
        let engine = VoiceEngine(.voicevox, address: server.address), output = AudioOutput()
        func start(_ text: String) async throws -> Double {
            let audio = try await engine.speak(text, voice: .standard, speed: 1, tuning: Tuning())
            await output.prepare()
            do { return try output.start(audio) } catch is Problem { throw XCTSkip("音の出力先が無い") }
        }
        // ページの起動と重なると、次の行へ進むのが0.5秒以上遅れることがある。その間に鳴り終わらない長さにする
        let long = try await start(String(repeating: "音の確認", count: 20))
        XCTAssertEqual(long, 12.8, accuracy: 0.1)
        await wait(5, "鳴り始める") { output.position > 0.05 }
        output.pause()
        let position = output.position
        XCTAssertLessThan(position, long)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(output.position, position, accuracy: 0.02)
        XCTAssertFalse(output.hasFinished)
        output.resume()
        await wait(5, "続きから鳴る") { output.position > position + 0.05 }
        // 次の声に替えて、最後まで鳴らす
        let short = try await start("音の確認")
        XCTAssertEqual(short, 0.64, accuracy: 0.1)
        await wait(5, "鳴り終わる") { output.hasFinished }
        XCTAssertEqual(output.position, short, accuracy: 0.01)
    }
}
