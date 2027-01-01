import Combine
import DubKit
import Foundation

/// 動画、訳、声をつないで、画面に出す状態を持つ。
@MainActor public final class DubController: ObservableObject {
    public enum Status: Equatable {
        case off
        case waiting                    // 動画を開いていない
        case startingEngine(EngineKind)
        case loading                    // 字幕を読み込んでいる
        case running(DubSession.Phase)
        case failed(Problem)
    }

    // MARK: 画面に出すもの

    @Published public private(set) var status: Status = .off { didSet { statusChanged(from: oldValue) } }
    @Published public private(set) var title = ""
    /// どの字幕を読んでいるか
    @Published public private(set) var source: String?
    @Published public private(set) var script: [Passage] = []
    @Published public private(set) var current: LineID?
    @Published public private(set) var voices: [Voice] = []
    /// 「試しに聴く」で声が出なかった理由
    @Published public private(set) var sampleProblem: Problem?

    // MARK: 利用者が選ぶもの

    /// 「この声で聴く」。入れている間は、開いた動画を続けて読む
    @Published public var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: "isOn")
            switched()
        }
    }
    @Published public var voice: Voice { didSet { if voice != oldValue { keep(voice, "voice"); revoice() } } }
    @Published public var speed: Double { didSet { if speed != oldValue { defaults.set(speed, forKey: "speed"); revoice() } } }
    @Published public var readings: [String: String] { didSet { if readings != oldValue { keep(readings, "readings"); revoice() } } }
    @Published private var tunings: [String: Tuning] { didSet { if tunings != oldValue { keep(tunings, "tunings"); revoice() } } }

    /// 今の声の話し方
    public var tuning: Tuning {
        get { tunings[voice.id] ?? Tuning() }
        set { tunings[voice.id] = newValue }
    }

    /// 保存した声。名前はsetNamesのどれか
    @Published public private(set) var sets: [String: VoiceSet] { didSet { if sets != oldValue { keep(sets, "sets") } } }
    public static let setNames = ["A", "B", "C", "D", "E"]

    /// 今の声と話し方が、どの名前で保存したものと同じか
    public var currentSet: String? {
        let now = VoiceSet(voice: voice, speed: speed, tuning: tuning)
        return DubController.setNames.first { sets[$0] == now }
    }

    public func save(as name: String) { sets[name] = VoiceSet(voice: voice, speed: speed, tuning: tuning) }
    public func forget(_ name: String) { sets[name] = nil }

    public func use(_ set: VoiceSet) {
        tunings[set.voice.id] = set.tuning
        speed = set.speed
        voice = set.voice
    }

    public static let speeds = 0.8...2.0

    // MARK: 端末の仕組みを使うもの

    /// 声のアプリを開く。入っていなければfalse
    public var openEngine: (EngineKind) -> Bool = { _ in false }
    /// 登録してあるDeepLのAPIキー
    public var deepLKey: () async -> String? = { nil }

    public let journal = Journal()
    private let stage: WebStage
    private let maker: VoiceMaker?
    private let output: VoiceOutput
    private let sampleOutput: VoiceOutput
    private let defaults: UserDefaults
    private let cacheFolder: URL

    private var watcher: Task<Void, Never>?
    private var session: DubSession?
    private var pendingChange: Task<Void, Never>?
    private var sampling: Task<Void, Never>?
    private var scripts: [String: [Passage]] = [:]
    /// 読めなかった動画。別の動画を開くか、もう一度試すまで触らない
    private var givenUp: String?
    /// 続けられなくなって、アプリが映像を止めた動画。次に読み始めるときは、映像も動かす
    private var interrupted: String?
    private var opened: Set<EngineKind> = []
    private var activity: (token: NSObjectProtocol, options: ProcessInfo.ActivityOptions)?
    /// 動画のページで待っているとき。再生が始まるのを待つ動画 (情報が届くのを待つ間はnil) と、待ち始めた時刻
    private var waiting: (video: String?, since: Date)?
    /// 動画の情報が届くのを待つ長さ (秒)
    static var patience = 10.0
    /// 声を作る速さ。読む速さに間に合っているかを、記録で確かめられるようにする
    private var made = (lines: 0, letters: 0, seconds: 0.0)

    /// makerを渡さなければ、VOICEVOXかAivisSpeechのアプリに声を作ってもらう。
    public init(stage: WebStage, maker: VoiceMaker? = nil, output: VoiceOutput? = nil, sampleOutput: VoiceOutput? = nil,
                defaults: UserDefaults = .standard, cacheFolder: URL? = nil) {
        self.stage = stage
        self.maker = maker
        self.output = output ?? AudioOutput()
        self.sampleOutput = sampleOutput ?? AudioOutput()
        self.defaults = defaults
        self.cacheFolder = cacheFolder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("io.github.boxpistols.koekae/translations")
        func saved<Value: Decodable>(_ key: String) -> Value? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
        }
        defaults.register(defaults: ["isOn": true, "speed": 1.3])
        isOn = defaults.bool(forKey: "isOn")
        speed = defaults.double(forKey: "speed")
        voice = saved("voice") ?? .standard
        tunings = saved("tunings") ?? [:]
        readings = saved("readings") ?? [:]
        sets = saved("sets") ?? [:]
    }

    /// 画面ができたら呼ぶ。
    public func start() {
        Task {
            await loadVoices()
            await engine(voice.engine).warmUp(voice)
        }
        switched()
    }

    private func keep(_ value: some Encodable, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    /// アプリを終える前に呼ぶ。YouTubeが小さい音量のまま覚えないよう、元に戻しておく。
    public func finish() async {
        watcher?.cancel()
        sampling?.cancel()
        session?.halt()
        output.stop()
        sampleOutput.stop()
        stage.isOn = false
        await stage.release()
    }

    // MARK: 操作

    public func jump(to line: LineID) { Task { await session?.jump(to: line) } }
    public func skip(_ step: Int) { Task { await session?.skip(step) } }

    public var isPlaying: Bool {
        guard case .running(let phase) = status else { return false }
        return ![.paused, .finished].contains(phase)
    }

    public func togglePlaying() { setPlaying(!isPlaying) }
    public func setPlaying(_ playing: Bool) { Task { await session?.setPlaying(playing) } }

    public func changeSpeed(by step: Double) {
        let new = ((speed + step) * 10).rounded() / 10
        speed = min(DubController.speeds.upperBound, max(DubController.speeds.lowerBound, new))
    }

    /// うまくいかなかった動画を、もう一度始める。
    public func retry() {
        givenUp = nil
        opened = []
    }

    /// 今の声で、短い文を読む。
    public func playSample() {
        let line = current.flatMap { id in script[id.passage].lines?[id.index].text }
        let speak = speaker()
        sampling?.cancel()
        sampling = Task {
            do {
                try await checkVoice()
                let audio = try await speak(line ?? "この声で動画を読みます。ReactやTypeScriptの話も、聞き取りやすいですか。")
                await sampleOutput.prepare()
                try Task.checkCancellation() // 作る間に、別の声を試したか、動画を読み始めた
                _ = try sampleOutput.start(audio)
                sampleProblem = nil
            } catch {
                guard !Task.isCancelled else { return }
                sampleProblem = error as? Problem ?? Problem("この声では読めませんでした")
            }
        }
    }

    // MARK: 声

    public func address(of kind: EngineKind) -> URL {
        defaults.string(forKey: kind.rawValue + "Address").flatMap(URL.init(string:)) ?? kind.defaultAddress
    }

    public func setAddress(_ text: String, of kind: EngineKind) {
        let former = address(of: kind)
        let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
        if let url, url.host != nil, url != kind.defaultAddress {
            defaults.set(url.absoluteString, forKey: kind.rawValue + "Address")
        } else {
            defaults.removeObject(forKey: kind.rawValue + "Address")
        }
        // 読んでいる途中なら、続きは新しい接続先で作る
        if kind == voice.engine, address(of: kind) != former { session?.change(speak: speaker()) }
        Task { await loadVoices() }
    }

    public func isRunning(_ kind: EngineKind) async -> Bool { await engine(kind).isRunning() }

    public func loadVoices() async {
        let kinds = maker == nil ? EngineKind.allCases : [.voicevox]
        let addresses = kinds.map { address(of: $0) }
        var found: [Voice] = []
        for kind in kinds { found += (try? await engine(kind).voices()) ?? [] }
        // 途中でやめたときは一部しか届かず、待つ間に接続先が変わったときは前の接続先の声が届く
        if !found.isEmpty, !Task.isCancelled, kinds.map({ address(of: $0) }) == addresses { voices = found }
    }

    private func engine(_ kind: EngineKind) -> VoiceMaker { maker ?? VoiceEngine(kind, address: address(of: kind)) }

    /// 声のアプリの版が古いと、選んである声が入っていないことがある。
    private func checkVoice() async throws {
        let voice = voice
        func isMissing() -> Bool { voices.contains { $0.engine == voice.engine } && !voices.contains { $0.id == voice.id } }
        guard isMissing() else { return }
        await loadVoices()
        if isMissing() { throw engine(voice.engine).missing(voice) }
    }

    private func speaker() -> (String) async throws -> Data {
        let engine = engine(voice.engine), voice = voice, speed = speed, tuning = tuning, words = Readings(custom: readings)
        return { [weak self] text in
            let started = Date()
            let audio = try await engine.speak(words.apply(to: text), voice: voice, speed: speed, tuning: tuning)
            self?.noteSpeed(of: text, Date().timeIntervalSince(started))
            return audio
        }
    }

    private func noteSpeed(of text: String, _ seconds: Double) {
        made = (made.lines + 1, made.letters + text.count, made.seconds + seconds)
        guard [1, 10].contains(made.lines) || made.lines % 50 == 0 else { return }
        journal.note("声 \(made.lines)文 \(made.letters)文字 → \(String(format: "%.1f", made.seconds))秒で作成")
    }

    /// 声や話し方が変わった。読んでいる途中なら今の文を読み直し、そうでなければ短い文で聴かせる。
    private func revoice() {
        pendingChange?.cancel()
        pendingChange = Task {
            try? await Task.sleep(nanoseconds: 250_000_000) // つまみを動かしている間は待つ
            guard !Task.isCancelled else { return }
            session?.silentRate = speed
            session?.change(speak: speaker())
            if case .failed(let problem) = status, problem.remedy == .chooseVoice {
                givenUp = nil // 選び直した声で、止まっていた動画を始める
            } else if !isPlaying {
                playSample()
            }
        }
    }

    // MARK: 動画を見張る

    private func switched() {
        givenUp = nil
        interrupted = nil
        waiting = nil
        let previous = watcher, session = session
        previous?.cancel()
        self.session = nil
        clear()
        show(isOn ? .waiting : .off)
        stage.isOn = isOn
        watcher = Task {
            // 前の処理が終わってから始める。順が前後すると、元の音と声が重なる
            await session?.stop()
            if !isOn { await stage.release() }
            await previous?.value
            guard isOn else { return await stage.release() }
            while !Task.isCancelled {
                await look()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    // 動画を開いていない間も繰り返し呼ばれる。同じ値でも書き換えると、画面をそのたびに描き直すので、変わったときだけにする
    private func show(_ new: Status) { if status != new { status = new } }

    private func clear() {
        if !script.isEmpty { script = [] }
        if current != nil { current = nil }
        if source != nil { source = nil }
        if !title.isEmpty { title = "" }
    }

    private func look() async {
        let video = await stage.video(), state = await stage.state()
        guard !Task.isCancelled else { return }
        guard let video else {
            givenUp = nil
            clear()
            guard let state, state.videoID != nil else {
                waiting = nil
                show(.waiting)
                return
            }
            if state.isAdvert { return await waitForAdvert() }
            if canWait(DubController.patience, for: nil) {
                // 準備の間に元の音が漏れないよう、先に消しておく
                await stage.takeOver()
                show(.loading)
            } else {
                await stage.release()
                show(.failed(Problem("再生できない動画のようです。ページの案内を見てください")))
            }
            return
        }
        // 声のアプリが後から起動したら、続きを始める
        if givenUp == video.id, case .failed(let problem) = status, case .openEngine(let kind) = problem.remedy,
           await engine(kind).isRunning() { givenUp = nil }
        // 読めなかった動画は、元の音で流す。ページを読み直すと、ページの側でまた消しているので、見るたびに戻す
        if givenUp == video.id { return await stage.release() }
        givenUp = nil
        guard let state else { return }
        if state.isAdvert { return await waitForAdvert() }
        // 再生が始まるまでは、字幕が届かず、広告が挟まるかどうかも分からない
        if video.isPlayable, !video.isLive, !state.hasStarted, canWait(3, for: video.id) {
            await stage.takeOver()
            if state.isPaused { await stage.setPlaying(true) } // 低電力モードなどでは、開いただけでは始まらない
            show(.loading)
            return
        }
        waiting = nil
        await dub(video, from: state)
    }

    /// 待ち始めてから、決めた長さ (秒) がたっていないか。
    private func canWait(_ seconds: Double, for video: String?) -> Bool {
        let since = waiting?.video == video ? waiting?.since ?? Date() : Date()
        waiting = (video, since)
        return Date().timeIntervalSince(since) < seconds
    }

    /// 広告は元の音のまま流し、終わってから始める。
    private func waitForAdvert() async {
        waiting = nil
        await stage.takeOver()
        show(.running(.advert))
    }

    private func dub(_ video: Video, from beginning: VideoState) async {
        title = video.title
        show(.loading)
        await stage.takeOver()
        do {
            if !video.isPlayable { throw Problem("再生できない動画です。ページの案内を見てください", .retry) }
            if video.isLive { throw Problem("ライブ配信は読めません。録画に字幕が付くと読めます") }
            try await wake(voice.engine, for: video)
            try await checkVoice()
            let (passages, translate) = try await prepareScript(of: video)
            await output.prepare()
            try Task.checkCancellation()
            // 準備の間に進んだ分を戻して、最初の文から読む
            if let now = await stage.state(), now.videoID == video.id, !now.isAdvert, now.seeks == beginning.seeks,
               now.time - beginning.time > 0.5 { await stage.seek(to: beginning.time) }

            let session = DubSession(videoID: video.id, passages: passages, stage: stage, output: output,
                                     translate: translate, speak: speaker())
            session.silentRate = speed
            session.onNote = { [weak self] in self?.journal.note($0) }
            session.onChange = { [weak self, weak session] in
                guard let self, let session, session === self.session else { return }
                if self.script != session.passages { self.script = session.passages }
                if self.current != session.current { self.current = session.current }
                self.show(.running(session.phase))
            }
            self.session = session
            script = passages
            let isHeld = interrupted == video.id
            interrupted = nil
            await session.run(isHeld: isHeld)
            guard !Task.isCancelled else { return }
            if case .failed(let problem) = session.phase {
                if session.wasPlaying { interrupted = video.id }
                throw problem
            }
            self.session = nil // 別の動画へ移った
            clear()
            show(.loading)
        } catch {
            guard !Task.isCancelled else { return }
            session = nil
            givenUp = video.id
            await stage.release()
            show(.failed(error as? Problem ?? Problem(error.localizedDescription, .retry)))
        }
    }

    /// 声のアプリが動いていなければ、開いて準備ができるまで待つ。
    private func wake(_ kind: EngineKind, for video: Video) async throws {
        let engine = engine(kind)
        if await engine.isRunning() {
            if !voices.contains(where: { $0.engine == kind }) { await loadVoices() }
            return
        }
        try Task.checkCancellation() // 確かめる間に「この声で聴く」を切ったときは、開かない
        let problem = engine.notRunning
        guard opened.insert(kind).inserted, openEngine(kind) else { throw problem }
        show(.startingEngine(kind))
        await stage.setPlaying(false)
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            guard await engine.isRunning() else { continue }
            await loadVoices()
            await engine.warmUp(voice)
            await stage.setPlaying(true)
            show(.loading)
            return
        }
        interrupted = video.id
        throw problem
    }

    // MARK: 台本

    private func prepareScript(of video: Video) async throws -> ([Passage], ((Passage) async throws -> String)?) {
        let key = await deepLKey()
        guard let choice = chooseCaption(from: video.tracks, original: video.originalLanguage, canTranslate: key != nil) else {
            throw Problem("字幕が無い動画です。元の音声で流します")
        }
        source = choice.label
        let passages: [Passage]
        if let loaded = scripts[video.id + choice.label] {
            passages = loaded
        } else {
            passages = try await loadCaptions(of: video, choice)
            scripts[video.id + choice.label] = passages
        }
        guard choice.route == .deepL, let key else { return (passages, nil) }

        let deepL = DeepL(key: key, address: defaults.string(forKey: "deepLAddress").flatMap(URL.init(string:)))
        let memory = TranslationMemory(videoID: video.id, folder: cacheFolder)
        return (passages, { passage in
            let text = passage.source ?? ""
            return try await memory.translation(of: text) {
                let around = passages.filter { abs($0.id - passage.id) == 1 }.compactMap(\.source)
                return try await deepL.translate(text, context: ([video.title] + around).joined(separator: "\n"))
            }
        })
    }

    private func loadCaptions(of video: Video, _ choice: CaptionChoice) async throws -> [Passage] {
        let file = await stage.captions(of: video.id, track: choice.track.id,
                                        translatedTo: choice.route == .youTubeTranslation ? "ja" : nil)
        journal.note("字幕 \(video.tracks.map(\.id)) → \(choice.track.id) \(choice.route) HTTP \(file?.status ?? -1) \(file?.text.utf8.count ?? 0)バイト \(file?.note ?? "")")
        if file?.status == 429 {
            throw Problem("YouTubeの自動翻訳が混み合っています。DeepLでも訳せます", .openTranslationSettings)
        }
        guard let file, file.status == 200, !file.text.isEmpty else {
            throw Problem("字幕を読み込めませんでした。動画の字幕を一度表示させてから、もう一度試してください", .retry)
        }
        let cues = try parseCaptions(json3: Data(file.text.utf8))
        let passages = choice.route == .deepL ? foreignScript(from: cues) : japaneseScript(from: cues)
        journal.note("字幕の区切り \(cues.count) → 段落 \(passages.count)")
        guard !passages.isEmpty else { throw Problem("字幕に読む文がありません。元の音声で流します") }
        return passages
    }

    // MARK: 記録と、Macに止められないようにする処理

    private func statusChanged(from old: Status) {
        guard status != old else { return }
        journal.note("\(status)")
        if status == .running(.speaking) { // 試しの声と、動画を読む声を重ねない
            sampling?.cancel()
            sampleOutput.stop()
            sampleProblem = nil
        }
        #if os(macOS)
        keepAwake()
        #endif
    }

    /// 動画を開いている間は、窓が隠れても処理を遅らされないようにする。遅れると、次の動画の元の音が漏れる。
    /// 再生中は、画面が消えるのも防ぐ。
    private func keepAwake() {
        var options: ProcessInfo.ActivityOptions?
        if isPlaying {
            options = [.userInitiated, .idleDisplaySleepDisabled]
        } else if status != .off, status != .waiting {
            options = .userInitiatedAllowingIdleSystemSleep
        }
        guard options != activity?.options else { return }
        let previous = activity
        activity = options.map { (token: ProcessInfo.processInfo.beginActivity(options: $0, reason: "動画の再生"), options: $0) }
        if let previous { ProcessInfo.processInfo.endActivity(previous.token) }
    }
}
