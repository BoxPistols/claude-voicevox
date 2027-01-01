import Foundation

/// 動画の今の様子。
public struct VideoState: Codable, Equatable, Sendable {
    public var videoID: String?
    public var time: Double
    public var isPaused: Bool
    /// 一度でも再生したか
    public var hasStarted: Bool
    public var hasEnded: Bool
    public var isAdvert: Bool
    /// 利用者が再生位置を動かした回数。アプリが動かした分は含めない
    public var seeks: Int
    /// 続きを映すデータが届いているか
    public var isReady: Bool

    public init(videoID: String?, time: Double, isPaused: Bool = false, hasStarted: Bool = true, hasEnded: Bool = false,
                isAdvert: Bool = false, seeks: Int = 0, isReady: Bool = true) {
        self.videoID = videoID
        self.time = time
        self.isPaused = isPaused
        self.hasStarted = hasStarted
        self.hasEnded = hasEnded
        self.isAdvert = isAdvert
        self.seeks = seeks
        self.isReady = isReady
    }
}

/// 動画のページ。
@MainActor public protocol VideoStage: AnyObject {
    /// 読み取れないとき (ページの移動中など) はnil
    func state() async -> VideoState?
    /// 元の音を消して、速さを動かせるようにする。広告は、そのままの音と速さで流す
    func takeOver() async
    /// 元の音と速さに戻す
    func release() async
    func setRate(_ rate: Double) async
    func setPlaying(_ playing: Bool) async
    func seek(to time: Double) async
}

/// 声の再生。
@MainActor public protocol VoiceOutput: AnyObject {
    /// 音を出す準備が済むまで待つ。最初に鳴らす前に呼ぶ
    func prepare() async
    /// 再生を始めて、長さ (秒) を返す。音を出せないときはProblemを投げる
    func start(_ audio: Data) throws -> Double
    func pause()
    func resume()
    func stop()
    /// 再生した長さ (秒)
    var position: Double { get }
    var hasFinished: Bool { get }
}

extension VoiceOutput {
    public func prepare() async {}
}

/// 1本の動画を、別の声で最後まで読む。
///
/// 声を先頭に立てて、映像を声に合わせる。0.1秒ごとに動画の様子を見て、次の動きを決める。
@MainActor
public final class DubSession {
    public enum Phase: Equatable, Sendable {
        case translating   // 訳を待っている。映像は止めてある
        case synthesizing  // 声ができるのを待っている。映像は止めてある
        case speaking
        case silent        // 話していない場面。映像だけが進む
        case stalled       // 映像が進まない。多くは、データが届くのを待っている
        case paused
        case advert        // 広告。元の音のまま流す
        case finished
        case failed(Problem)
    }

    public private(set) var phase: Phase = .synthesizing { didSet { if phase != oldValue { onChange() } } }
    public private(set) var passages: [Passage] { didSet { onChange() } }
    public private(set) var current: LineID? { didSet { if current != oldValue { onChange() } } }
    /// 続けられなくなったときに、再生中だったか
    public private(set) var wasPlaying = false
    public var onChange: () -> Void = {}
    /// うまく動かないときに、原因を調べるための記録
    public var onNote: (String) -> Void = { _ in }
    /// 話していない場面での映像の速さ
    public var silentRate = 1.0

    private let videoID: String
    private let stage: VideoStage
    private let output: VoiceOutput
    private let translate: ((Passage) async throws -> String)?
    private var speak: (String) async throws -> Data

    /// 次に読む文。最後まで読んだらnil
    private var cursor: LineID?
    /// 訳が済んだら、この時刻にあたる文から読む
    private var landing: Double?
    private var speaking: (line: Line, slot: ClosedRange<Double>, length: Double)?
    /// 直前の文が受け持った映像の終わり。次の文の始まりまであいていれば、話の無い場面とみなす
    private var spokenUntil = -Double.infinity

    private var audio: [LineID: Data] = [:]
    private var unreadable: Set<LineID> = []
    /// 続けて読めなかった文の数
    private var rejections = 0
    private var making: LineID?
    private var translating: Set<Int> = []
    /// 声を変えたとき、前の声で作りかけていたものを捨てるための番号
    private var generation = 0

    private var isRunning = false
    private var isHolding = false
    private var hasEnded = false
    private var releasedAt = -Double.infinity
    private var soughtAt = -Double.infinity
    /// 映像の今の位置
    private var position = 0.0
    /// 映像が最後に進んだときの、位置と時刻
    private var moved = (to: -Double.infinity, at: 0.0)
    /// それから再生し直した回数
    private var restarts = 0
    /// 速さを最後に変えたときの、位置と時刻と、読んでいた文
    private var rated: (from: Double, at: Double, line: LineID?) = (-.infinity, -.infinity, nil)
    private var knownSeeks: Int?
    private var rate = 1.0
    private let now: () -> Double

    private static let ahead = 6          // 先に作っておく文の数
    private static let passagesAhead = 3  // 先に訳しておく段落の数

    public init(videoID: String, passages: [Passage], stage: VideoStage, output: VoiceOutput,
                translate: ((Passage) async throws -> String)? = nil,
                speak: @escaping (String) async throws -> Data,
                now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.videoID = videoID
        self.passages = passages
        self.stage = stage
        self.output = output
        self.translate = translate
        self.speak = speak
        self.now = now
    }

    // MARK: 操作

    /// 止めるか、動画が変わるか、続けられなくなるまで動く。
    /// - Parameter isHeld: アプリの都合で映像を止めてあるか。止めてあれば、声ができたところで動かす
    public func run(isHeld: Bool = false) async {
        guard !Task.isCancelled else { return }
        isHolding = isHeld
        await begin()
        while isRunning, !Task.isCancelled {
            let wait = await tick()
            try? await Task.sleep(nanoseconds: UInt64(max(0.01, wait) * 1e9))
        }
    }

    /// テストでは、これとtick()を使って時間を自分で進める。
    func begin() async {
        isRunning = true
        await stage.takeOver()
    }

    /// 元の音声に戻す。
    public func stop() async {
        halt()
        await letGo()
        await stage.release()
    }

    /// 声を止めて、もう鳴らさない。映像には触らない。
    public func halt() {
        isRunning = false
        generation += 1
        output.stop()
        speaking = nil
    }

    /// 声や話し方を変える。読んでいる文は、新しい声で読み直す。
    public func change(speak: @escaping (String) async throws -> Data) {
        self.speak = speak
        generation += 1
        audio = [:]
        unreadable = []
        rejections = 0
        making = nil
        if let line = speaking?.line {
            output.stop()
            speaking = nil
            cursor = line.id
        }
    }

    /// 台本の文から読む。止まっていれば動かす。
    public func jump(to id: LineID) async {
        guard passages.indices.contains(id.passage) else { return }
        output.stop()
        speaking = nil
        spokenUntil = -.infinity
        landing = nil
        cursor = id
        await seek(to: line(id)?.start ?? passages[id.passage].start)
        if phase == .paused || phase == .finished { await play() }
    }

    /// 前後の文へ動く。読み始めて2秒を過ぎていれば、「前へ」でその文の頭に戻る。
    public func skip(_ step: Int) async {
        guard let here = speaking?.line.id ?? cursor ?? current else { return }
        if step < 0, speaking != nil, output.position > 2 { return await jump(to: here) }
        if let target = step > 0 ? after(here) : before(here) { await jump(to: target) }
    }

    public func setPlaying(_ playing: Bool) async {
        if playing { return await play() }
        isHolding = false
        releasedAt = -.infinity
        await stage.setPlaying(false)
    }

    private func play() async {
        releasedAt = now()
        await stage.setPlaying(true)
    }

    // MARK: 0.1秒ごとの判断

    /// 動画を動かすのを待つ間に止められたら、もう変えない。続けられなくなった理由を消してしまう
    private func enter(_ new: Phase) { if isRunning { phase = new } }

    /// 次に見るまでの秒数を返す。
    func tick() async -> Double {
        guard let video = await stage.state(), isRunning else { return 0.2 }
        guard video.videoID == videoID else { // 別の動画へ移った
            halt()
            return 0
        }
        hasEnded = video.hasEnded
        position = video.time
        if video.isAdvert {
            moved.at = now()
            if phase != .advert {
                output.pause()
                enter(.advert)
                await letGo() // 声を待って止めたのと同時に始まった広告も、流す
            }
            return 0.2
        }
        if phase == .advert {
            await stage.takeOver()
            rate = 1
            // 広告の出入りでも再生位置は動く。利用者の操作とは数えない
            if knownSeeks != nil { knownSeeks = video.seeks }
            enter(speaking == nil ? .silent : .speaking)
            output.resume()
        }
        if video.seeks != knownSeeks {
            knownSeeks = video.seeks
            output.stop()
            speaking = nil
            land(at: video.time)
        }
        prepare()

        // 再生を頼んだ直後は、まだ止まって見えることがある
        if video.isPaused, !video.hasEnded, !isHolding, now() - releasedAt > 1 {
            moved.at = now()
            if phase != .paused {
                output.pause()
                enter(.paused)
            }
            return 0.15
        }
        if phase == .paused {
            enter(speaking == nil ? .silent : .speaking)
            output.resume()
        }
        await restartIfStuck(video)
        guard isRunning else { return 0 } // 映像を再生し直す間に止められた
        return await advance(video)
    }

    /// 再生中のはずの映像が進まないときは、再生し直す。動画を切り替えた直後に、まれに起きる。
    private func restartIfStuck(_ video: VideoState) async {
        // 止まっている間も、読み取った位置はごくわずかに揺れる
        if abs(video.time - moved.to) > 0.02 {
            moved = (video.time, now())
            restarts = 0
        } else if video.isPaused || video.hasEnded || isHolding {
            moved.at = now()
        }
        guard now() - moved.at > DubSession.stuck else { return }
        moved.at = now()
        restarts += 1
        onNote("映像が進まないので再生し直す \(restarts)回目 \(video.isReady ? "データあり" : "データ待ち")")
        await stage.setPlaying(false)
        // それでも進まないときは、少し先へ移ると動き出す。データを待っているだけなら、待ち続ける
        if restarts > 1, video.isReady { await seek(to: video.time + 0.1) }
        await play()
    }

    private func advance(_ video: VideoState) async -> Double {
        if let speaking {
            if !output.hasFinished {
                await follow(video.time, speaking)
                return min(0.1, speaking.length - output.position)
            }
            cursor = after(speaking.line.id)
            spokenUntil = speaking.slot.upperBound
            self.speaking = nil
        }
        guard let id = cursor else {
            await set(rate: 1)
            await letGo()
            current = nil
            enter(.finished)
            return 0.3
        }
        guard passages[id.passage].lines != nil else {
            return await waitOrRun(until: passages[id.passage].start, video, .translating)
        }
        if let landing { // 訳を待っていた間に決められなかった、読み始めの文を決める
            self.landing = nil
            cursor = locate(landing)
            return 0
        }
        guard let line = line(id), !unreadable.contains(id) else {
            cursor = after(id)
            return 0
        }
        guard let data = audio[id] else { return await waitOrRun(until: line.start, video, .synthesizing) }

        // 話していない場面が残っていれば、そこまで映像だけを進める
        let gap = line.start - video.time
        if gap > 0.15, line.start - spokenUntil > 0.15, !video.hasEnded { return await runSilently(gap) }
        if abs(gap) > 2 {
            let generation = self.generation
            await seek(to: line.start)
            // 映像が動くのを待つ間に、止められたか、別の文や声を選ばれた
            guard isRunning, generation == self.generation, cursor == id else { return 0 }
        }
        let length: Double
        do {
            length = try output.start(data)
        } catch let problem as Problem { // 音を出せない
            await fail(problem)
            return 0
        } catch { // 音声のデータが壊れている
            unreadable.insert(id)
            return 0
        }
        speaking = (line, line.start...slotEnd(of: line, length: length), length)
        current = id
        enter(.speaking)
        await follow(position, speaking!)
        await letGo()
        return min(0.1, length)
    }

    /// 声の準備を待つ。読む場所まで映像が来ていなければ、その間は映像を進める。
    private func waitOrRun(until start: Double, _ video: VideoState, _ reason: Phase) async -> Double {
        let gap = start - video.time
        if gap > 0.5, !video.hasEnded { return await runSilently(gap) }
        if !isHolding || !video.isPaused {
            isHolding = true
            await stage.setPlaying(false)
        }
        enter(reason)
        return 0.05
    }

    private func runSilently(_ gap: Double) async -> Double {
        await set(rate: silentRate)
        await letGo()
        enter(restarts > 0 ? .stalled : .silent)
        return min(0.1, max(0.01, gap / silentRate))
    }

    private func follow(_ time: Double, _ speaking: (line: Line, slot: ClosedRange<Double>, length: Double)) async {
        switch Pacing.follow(slot: speaking.slot, voice: speaking.length, spoken: output.position, video: time) {
        case .rate(let new):
            // 速さは文の始まりに決める。途中では、このままだと文の終わりで0.3秒より外れるときだけ直す
            let error = abs(new - rate) * max(0, speaking.length - output.position)
            if error > 0.3, rated.line != speaking.line.id || now() - rated.at > 1 { await set(rate: new) }
        // 読み込みの遅い回線で飛ばし続けないよう、間をあける
        case .seek(let target) where now() - soughtAt > 3: await seek(to: target)
        case .seek(let target): await set(rate: target > time ? Pacing.rates.upperBound : Pacing.rates.lowerBound)
        }
    }

    /// 速さを変えると、映像は少しの間止まることがある。変え続けると動き出せないので、
    /// 前の変更の後に映像が進んだのを見てから、次を頼む。
    private func set(rate new: Double) async {
        guard abs(new - rate) > 0.01 else { return }
        guard isHolding || (now() - rated.at > 0.3 && abs(position - rated.from) > 0.05) else { return }
        rate = new
        rated = (position, now(), speaking?.line.id)
        await stage.setRate(new)
    }

    private func seek(to time: Double) async {
        soughtAt = now()
        position = max(0, time)
        moved = (position, now())
        await stage.seek(to: position)
    }

    private func letGo() async {
        guard isHolding else { return }
        isHolding = false
        // 終わった動画を再生すると、最初から始まってしまう
        if !hasEnded { await play() }
    }

    // MARK: 台本の中の位置

    private func line(_ id: LineID) -> Line? {
        guard passages.indices.contains(id.passage), let lines = passages[id.passage].lines,
              lines.indices.contains(id.index) else { return nil }
        return lines[id.index]
    }

    /// 次の文。まだ訳していない段落では、その先頭を指す。
    private func after(_ id: LineID) -> LineID? {
        if let lines = passages[id.passage].lines, id.index + 1 < lines.count { return LineID(id.passage, id.index + 1) }
        return passages[(id.passage + 1)...].first { $0.lines?.isEmpty != true }.map { LineID($0.id, 0) }
    }

    private func before(_ id: LineID) -> LineID? {
        if id.index > 0 { return LineID(id.passage, id.index - 1) }
        for p in stride(from: id.passage - 1, through: 0, by: -1) {
            guard let lines = passages[p].lines else { return LineID(p, 0) }
            if !lines.isEmpty { return LineID(p, lines.count - 1) }
        }
        return nil
    }

    private func land(at time: Double) {
        spokenUntil = -.infinity
        landing = time
        cursor = locate(time)
        if let cursor, passages[cursor.passage].lines != nil { landing = nil }
    }

    /// その時刻に話されている文。ほとんど終わっていれば次の文。
    private func locate(_ time: Double) -> LineID? {
        guard !passages.isEmpty else { return nil }
        let p = passages.lastIndex { $0.start <= time + 0.2 } ?? 0
        let first = LineID(p, 0)
        guard let lines = passages[p].lines else { return time > passages[p].end + 1 ? after(first) : first }
        guard let i = lines.lastIndex(where: { $0.start <= time + 0.2 }) else { return lines.isEmpty ? after(first) : first }
        let nearlyOver = time > lines[i].start + (lines[i].end - lines[i].start) * 0.7
        return nearlyOver ? after(LineID(p, i)) : LineID(p, i)
    }

    /// 次の文が始まる時刻。
    private func startOfNext(_ line: Line) -> Double? {
        after(line.id).map { self.line($0)?.start ?? passages[$0.passage].start }
    }

    /// 話が続いていれば次の文の始まりまで、間があいていれば話し終わりまでを、その文の範囲とする。
    private func slotEnd(of line: Line, length: Double) -> Double {
        var end = max(line.end, line.start + 0.1)
        if let next = startOfNext(line), next >= line.start + 0.1, next - end < DubSession.silence { end = next }
        // 短い字幕が長く出ている場面は、実演を見せていることが多い。早送りせず、残りは話の無い場面として流す
        return min(end, line.start + max(0.1, length * DubSession.fastest))
    }

    /// これより長く映像が進まなければ、止まってしまったとみなす (秒)
    private static let stuck = 3.0
    /// これより長く話していなければ、話の無い場面とみなす (秒)
    private static let silence = 1.2
    /// 読んでいる間の映像の速さの上限
    private static let fastest = 2.5

    // MARK: 訳と声の準備

    private func prepare() {
        guard let from = speaking?.line.id ?? cursor else { return }
        if let translate {
            for p in from.passage..<min(from.passage + DubSession.passagesAhead, passages.count)
            where passages[p].lines == nil && !translating.contains(p) && translating.count < 2 {
                translating.insert(p)
                let passage = passages[p]
                Task { [weak self] in
                    do {
                        let text = try await translate(passage)
                        self?.passages[p].lines = lines(ofTranslation: text, in: passage)
                        self?.translating.remove(p)
                    } catch {
                        await self?.fail(error)
                    }
                }
            }
        }
        guard making == nil else { return }
        // 動画の始めに戻っても作り直しは速いので、読み終えた声は少しだけ残す
        if audio.count > 40 { audio = audio.filter { abs($0.key.passage - from.passage) < 15 } }
        var next: LineID? = from
        for _ in 0..<DubSession.ahead {
            guard let id = next, let line = line(id) else { return }
            if audio[id] == nil, !unreadable.contains(id) {
                make(line)
                return
            }
            next = after(id)
        }
    }

    private func make(_ line: Line) {
        making = line.id
        let speak = self.speak, generation = self.generation
        Task { [weak self] in
            let result: Result<Data, Error>
            do { result = .success(try await speak(line.text)) } catch { result = .failure(error) }
            guard let self, self.generation == generation else { return }
            self.making = nil
            switch result {
            case .success(let data):
                self.audio[line.id] = data
                self.rejections = 0
            case .failure(let error as Unreadable):
                self.unreadable.insert(line.id)
                self.rejections += 1
                // 続けて読めないのは、文のせいではない
                if self.rejections == 3 { await self.fail(error.problem) }
            case .failure(let error):
                await self.fail(error)
            }
        }
    }

    private func fail(_ error: Error) async {
        guard isRunning else { return }
        wasPlaying = phase != .paused && phase != .finished
        halt()
        isHolding = false
        // 音を戻すのを待つ間にrun()が終わっても、続けられなくなった理由が伝わるよう、先に残す
        phase = .failed(error as? Problem ?? Problem(error.localizedDescription, .retry))
        // 急に元の声が鳴らないよう、止めてから音を戻す
        await stage.setPlaying(false)
        await stage.release()
    }
}
