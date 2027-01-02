import XCTest
@testable import DubKit

/// 模擬の動画。テストが進めた分だけ時間が進む。
@MainActor private final class Stage: VideoStage {
    var time = 0.0, rate = 1.0, playing = true, isTaken = false, advert = false, stalled = false, stuck = false, frozen = false
    var length = 1000.0, seeks = 0, appSeeks: [Double] = [], id = "v"
    var log: [String] = []
    /// 速さを変えるたびに、映像が止まる長さ (秒)
    var pauseOnChange = 0.0, changes = 0
    private var cueing = 0.0
    /// 次に様子を見られた直後に起きること
    var afterLook: (() -> Void)?
    /// 次に位置を動かす間に起きること
    var duringSeek: (() async -> Void)?
    /// 次に映像を止める間に起きること
    var duringPause: (() async -> Void)?

    func advance(_ dt: Double) {
        if playing, cueing > 0 { cueing -= dt; return }
        if playing, !advert, !stalled, !stuck, !frozen { time = min(length, time + rate * dt) }
        if time >= length { playing = false }
    }
    func userSeeks(to t: Double) { time = t; seeks += 1 }

    func state() async -> VideoState? {
        defer { afterLook?(); afterLook = nil }
        return VideoState(videoID: id, time: time, isPaused: !playing, hasEnded: time >= length, isAdvert: advert, seeks: seeks, isReady: !stalled)
    }
    func takeOver() async { isTaken = true; rate = 1; log.append("take") }
    func release() async { isTaken = false; rate = 1; log.append("release") }
    func setRate(_ rate: Double) async {
        self.rate = rate
        changes += 1
        cueing = pauseOnChange
    }
    func setPlaying(_ playing: Bool) async {
        if !playing { stuck = false }
        self.playing = playing
        if playing, time >= length { userSeeks(to: 0) } // YouTubeは、終わった動画を最初から再生する
        guard !playing else { return }
        let event = duringPause
        duringPause = nil
        await event?()
    }
    func seek(to time: Double) async {
        self.time = time
        appSeeks.append(time)
        frozen = false
        let event = duringSeek
        duringSeek = nil
        await event?()
    }
}

/// 模擬の声。データの中身は「長さ 文」。
@MainActor private final class Output: VoiceOutput {
    var position = 0.0, length = 0.0, playing = false
    var spoken: [String] = []
    func advance(_ dt: Double) { if playing { position = min(length, position + dt) } }
    func start(_ audio: Data) throws -> Double {
        let parts = String(decoding: audio, as: UTF8.self).split(separator: " ", maxSplits: 1)
        length = Double(parts[0])!
        spoken.append(String(parts[1]))
        position = 0
        playing = true
        return length
    }
    func pause() { playing = false }
    func resume() { if length > 0 { playing = true } }
    func stop() { playing = false; position = 0; length = 0 }
    var hasFinished: Bool { position >= length }
}

@MainActor
final class DubSessionTests: XCTestCase {
    private let stage = Stage(), output = Output()
    private var clock = 0.0
    private var synthesisDelay = 0.05
    private var session: DubSession!
    /// 読んでいる間の、映像の遅れの最大 (秒)
    private var worst = 0.0
    private var notes: [String] = []

    private func data(_ length: Double, _ text: String) -> Data { Data("\(length) \(text)".utf8) }

    private func make(_ passages: [Passage], translate: ((Passage) async throws -> String)? = nil,
                      speak: ((String) async throws -> Data)? = nil) {
        session = DubSession(videoID: "v", passages: passages, stage: stage, output: output, translate: translate,
                             speak: speak ?? { Data("\(Double($0.count) * 0.12) \($0)".utf8) }, now: { [unowned self] in self.clock })
        session.onNote = { [unowned self] in self.notes.append($0) }
    }

    /// 0.02秒刻みで、時間の流れを早回しで再現する。
    private func play(_ seconds: Double, measuring: Bool = false, until done: () -> Bool = { false }) async {
        let end = clock + seconds
        var next = clock
        while clock < end, !done() {
            if clock >= next { next = clock + (await session.tick()) }
            await Task.yield()
            clock += 0.02
            stage.advance(0.02)
            output.advance(0.02)
            if measuring, session.phase == .speaking, let current = session.current, output.playing,
               let line = session.passages[current.passage].lines?[current.index] {
                let next = session.passages.flatMap { $0.lines ?? [] }.first { $0.id > current }
                let slotEnd = min(next?.start ?? line.end, line.start + output.length * 2.5)
                let expected = line.start + (slotEnd - line.start) * output.position / output.length
                worst = max(worst, abs(expected - stage.time))
            }
        }
    }

    private func script(_ items: [(String, Double, Double)]) -> [Passage] {
        items.enumerated().map { i, x in
            Passage(id: i, start: x.1, end: x.2, source: nil, lines: [Line(id: LineID(i, 0), text: x.0, start: x.1, end: x.2)])
        }
    }

    /// 3秒ごとに1文。声の長さはまちまち
    private func evenScript(_ n: Int = 20) -> [Passage] {
        script((0..<n).map { i -> (String, Double, Double) in
            let text = "文\(i)" + String(repeating: "あ", count: 8 + (i * 7) % 12), start = Double(i) * 3
            return (text, start, start + 3)
        })
    }

    func testReadsEveryLineInOrderAndKeepsThePictureTogether() async {
        make(evenScript())
        await session.begin()
        await play(120, measuring: true) { session.phase == .finished }
        XCTAssertEqual(output.spoken, evenScript().map { $0.lines![0].text })
        XCTAssertLessThan(worst, 0.8, "映像と声のずれ")
        XCTAssertEqual(stage.appSeeks, [])
        XCTAssertLessThan(clock, 20 * 3, "声が短ければ、元の動画より早く終わる")
        XCTAssertEqual(stage.rate, 1)
        XCTAssertTrue(stage.playing)
    }

    func testWaitsForTheVoiceWithThePictureStopped() async {
        make(evenScript(), speak: { text in
            try await Task.sleep(nanoseconds: 300_000_000)
            return Data("1.0 \(text)".utf8)
        })
        await session.begin()
        await play(1)
        XCTAssertEqual(session.phase, .synthesizing)
        XCTAssertFalse(stage.playing)
        XCTAssertEqual(stage.time, 0, accuracy: 0.1)
        try? await Task.sleep(nanoseconds: 400_000_000)
        await play(0.5)
        XCTAssertEqual(session.phase, .speaking)
        XCTAssertTrue(stage.playing)
    }

    func testPausingTheVideoPausesTheVoice() async {
        make(evenScript())
        await session.begin()
        await play(4)
        stage.playing = false
        await play(1.5)
        XCTAssertEqual(session.phase, .paused)
        let position = output.position, count = output.spoken.count
        await play(5)
        XCTAssertEqual(output.position, position)
        stage.playing = true
        await play(0.3)
        XCTAssertEqual(session.phase, .speaking)
        XCTAssertGreaterThan(output.position, position)
        XCTAssertEqual(output.spoken.count, count, "同じ文の途中から続ける")
    }

    func testSeekingMovesTheVoice() async {
        make(evenScript())
        await session.begin()
        await play(2)
        stage.userSeeks(to: 30.4)
        await play(0.4)
        XCTAssertEqual(session.current, LineID(10, 0))
        stage.userSeeks(to: 5.8) // 1文目の終わり際なので、次の文から
        await play(0.6)
        XCTAssertEqual(session.current, LineID(2, 0))
    }

    func testChoosingALineMovesThePicture() async {
        make(evenScript())
        await session.begin()
        await play(2)
        stage.playing = false
        await play(1.5)
        await session.jump(to: LineID(12, 0))
        await play(0.4)
        XCTAssertEqual(session.current, LineID(12, 0))
        XCTAssertEqual(stage.time, 36, accuracy: 1)
        XCTAssertTrue(stage.playing)
        await session.skip(1)
        await play(0.4)
        XCTAssertEqual(session.current, LineID(13, 0))
        await session.skip(-1)
        await play(0.4)
        XCTAssertEqual(session.current, LineID(12, 0))
    }

    func testAdvertsAreLeftAlone() async {
        make(evenScript())
        stage.advert = true
        await session.begin()
        await play(3)
        XCTAssertEqual(session.phase, .advert)
        XCTAssertEqual(output.spoken, [])
        stage.advert = false
        await play(2)
        XCTAssertEqual(session.phase, .speaking)
        // 途中の広告。戻ったら同じ文の続きから
        let count = output.spoken.count, position = output.position
        stage.advert = true
        await play(5)
        XCTAssertEqual(output.position, position, accuracy: 0.3)
        stage.advert = false
        stage.seeks += 1
        await play(0.3)
        XCTAssertEqual(output.spoken.count, count)
        XCTAssertTrue(output.playing)
        XCTAssertFalse(stage.log.contains("release"), "途中で手放すと、広告が終わった直後に元の声が漏れる")
    }

    func testAdvertStartingWhileWaitingForTheVoiceIsPlayed() async {
        make(evenScript(), speak: { _ in
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return Data()
        })
        await session.begin()
        stage.afterLook = { [stage] in stage.advert = true }
        await play(1)
        XCTAssertEqual(session.phase, .advert)
        XCTAssertTrue(stage.playing)
        stage.advert = false
        await play(1)
        XCTAssertEqual(session.phase, .synthesizing)
        XCTAssertFalse(stage.playing)
    }

    func testSilentScenesArePlayedNotSkipped() async {
        make(script([("はじめの文です", 0, 2), ("実演の後の文です", 20, 22)]))
        await session.begin()
        await play(3)
        XCTAssertEqual(session.phase, .silent)
        XCTAssertEqual(stage.rate, 1)
        await play(30) { output.spoken.count == 2 }
        XCTAssertEqual(stage.time, 20, accuracy: 0.4)
        XCTAssertEqual(stage.appSeeks, [])
    }

    func testShortCaptionShownForLongIsNotRushed() async {
        // 「実行します」だけが15秒出続ける場面
        make(script([("実行します", 0, 15), ("終わりました", 15, 17)]))
        await session.begin()
        var fastest = 0.0
        await play(30) { fastest = max(fastest, stage.rate); return output.spoken.count == 2 }
        XCTAssertLessThan(fastest, 3.2)
        XCTAssertGreaterThan(clock, 12, "実演の場面を飛ばさない")
        XCTAssertEqual(stage.appSeeks, [])
    }

    func testCatchesUpAfterTheVideoStalls() async {
        make(evenScript())
        await session.begin()
        await play(5)
        stage.stalled = true
        await play(8)
        XCTAssertGreaterThan(output.spoken.count, 4, "映像が止まっても声は続く")
        stage.stalled = false
        await play(5)
        worst = 0
        await play(6, measuring: true)
        XCTAssertLessThan(worst, 1)
    }

    /// MP4をそのまま再生するページでは、速さを変えるたびに再生の準備がやり直しになる。
    func testPictureKeepsMovingWhenEachChangeOfSpeedStopsItBriefly() async {
        stage.pauseOnChange = 0.25
        make(evenScript())
        await session.begin()
        await play(3)
        XCTAssertGreaterThan(stage.time, 1.5, "映像が動き出す")
        await play(120, measuring: true) { session.phase == .finished }
        XCTAssertEqual(output.spoken.count, 20)
        XCTAssertLessThan(worst, 1.5)
        XCTAssertLessThan(Double(stage.changes) / clock, 1.5, "1秒あたりの、速さを変えた回数")
    }

    func testSpeedIsRightAfterJumpingBack() async {
        make(script([("長い", 0, 2), ("次", 2, 5), ("最後", 5, 8)]), speak: { text in
            let length = text == "長い" ? 20.0 : 2.0
            return Data("\(length) \(text)".utf8)
        })
        await session.begin()
        await play(60) { output.spoken.count == 2 }
        XCTAssertEqual(stage.appSeeks, [2], "進みすぎた映像を、次の文の始まりへ戻す")
        XCTAssertEqual(stage.rate, 1.5, accuracy: 0.05)
    }

    func testStartsThePictureAgainWhenItIsStuck() async {
        make(script([("始めの文です", 1, 4)]))
        stage.stuck = true // 再生中と言いながら、進まない
        await session.begin()
        await play(1.5)
        XCTAssertEqual(session.phase, .silent)
        XCTAssertEqual(stage.time, 0)
        await play(4) { session.phase == .speaking }
        XCTAssertEqual(session.phase, .speaking)
        XCTAssertEqual(output.spoken, ["始めの文です"])
        XCTAssertEqual(stage.appSeeks, [])
    }

    func testMovesThePictureSlightlyWhenStartingAgainIsNotEnough() async {
        make(script([("始めの文です", 1, 4)]))
        stage.frozen = true // 再生し直しても、別の位置へ移るまで進まない
        await session.begin()
        await play(4)
        XCTAssertEqual(session.phase, .stalled)
        await play(5) { session.phase == .speaking }
        XCTAssertEqual(session.phase, .speaking)
        XCTAssertEqual(stage.appSeeks, [0.1])
    }

    func testBreaksAreNotMistakenForAStuckPicture() async {
        make(evenScript())
        await session.begin()
        await play(1)
        // 様子を見た直後に止まると、動き出したときの位置は、前に見たときと同じになる
        stage.afterLook = { [stage] in stage.playing = false }
        await play(5)
        stage.playing = true
        await play(1)
        XCTAssertEqual(notes, [], "利用者が止めていた間は、数えない")
        stage.afterLook = { [stage] in stage.advert = true }
        await play(5)
        stage.advert = false
        await play(1)
        XCTAssertEqual(notes, [], "広告の間は、数えない")
        XCTAssertEqual(session.phase, .speaking)
    }

    func testWaitsForTheDataToArrive() async {
        make(script([("始めの文です", 1, 4)]))
        stage.stalled = true
        await session.begin()
        await play(20)
        XCTAssertEqual(session.phase, .stalled)
        XCTAssertEqual(stage.appSeeks, [], "届いている途中のデータを、取り直させない")
        stage.stalled = false
        await play(3) { session.phase == .speaking }
        XCTAssertEqual(session.phase, .speaking)
    }

    func testTranslatesOnlyWhatIsNeeded() async {
        var asked: [Int] = []
        let passages = (0..<10).map { Passage(id: $0, start: Double($0) * 20, end: Double($0) * 20 + 20, source: "source \($0)", lines: nil) }
        make(passages, translate: { passage in
            asked.append(passage.id)
            return "これは段落\(passage.id)の一文目です。続いて二文目です。最後に三文目を読みます。"
        })
        stage.time = 47 // 段落2の途中から始める
        await session.begin()
        await play(1)
        XCTAssertEqual(asked.sorted(), [2, 3, 4])
        XCTAssertEqual(session.current, LineID(2, 1), "時刻にあたる文から読む")
        await play(200) { session.phase == .finished }
        XCTAssertEqual(output.spoken.count, 2 + 7 * 3)
        XCTAssertEqual(asked.sorted(), Array(2...9))
        XCTAssertEqual(session.passages[0].lines, nil)
    }

    func testStopsWithAReasonWhenTranslationFails() async {
        make([Passage(id: 0, start: 0, end: 20, source: "x", lines: nil)], translate: { _ in throw Problem("使い切りました") })
        await session.begin()
        await play(1)
        XCTAssertEqual(session.phase, .failed(Problem("使い切りました")))
        XCTAssertFalse(stage.isTaken)
        XCTAssertFalse(stage.playing, "急に元の声を鳴らさない")
        XCTAssertTrue(session.wasPlaying)
    }

    func testTryingAgainMovesThePictureThatTheAppStopped() async {
        stage.playing = false
        make(evenScript())
        let run = Task { await session.run(isHeld: true) }
        for _ in 0..<100 where output.spoken.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(session.phase, .speaking)
        XCTAssertTrue(stage.playing)
        session.halt()
        await run.value
        XCTAssertFalse(output.playing, "やめた後は鳴らさない")
    }

    func testFailureWhilePausedStaysPaused() async {
        stage.playing = false
        make([Passage(id: 0, start: 0, end: 20, source: "x", lines: nil)], translate: { _ in
            try await Task.sleep(nanoseconds: 50_000_000)
            throw Problem("使い切りました")
        })
        await session.begin()
        await play(1.5)
        XCTAssertEqual(session.phase, .paused)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(session.phase, .failed(Problem("使い切りました")))
        XCTAssertFalse(session.wasPlaying)
    }

    func testChoicesMadeWhileThePictureMovesAreKept() async {
        for choosesLine in [true, false] {
            stage.time = 0
            output.spoken = []
            make(evenScript())
            await session.begin()
            await play(0.02) // 声を作り始める
            stage.time = 5   // その間に、映像が先へ進んでしまった
            stage.duringSeek = { [unowned self] in
                if choosesLine { await session.jump(to: LineID(3, 0)) } else { session.change(speak: { Data("0.8 新\($0)".utf8) }) }
            }
            await play(0.5)
            XCTAssertTrue(output.spoken.first?.hasPrefix(choosesLine ? "文3" : "新文0") == true, "\(output.spoken)")
            session.halt()
        }
    }

    func testUnreadableLineIsSkipped() async {
        make(evenScript(4), speak: { text in
            if text.hasPrefix("文1") { throw Unreadable(Problem("この声では読めません", .chooseVoice)) }
            return Data("1.5 \(text)".utf8)
        })
        await session.begin()
        await play(30) { session.phase == .finished }
        XCTAssertEqual(output.spoken.map { String($0.prefix(2)) }, ["文0", "文2", "文3"])
    }

    /// 映像を止めて元の音に戻すのを待つ間に、見張りが終わっても、理由は伝わっている
    func testReasonIsKnownBeforeTheVideoIsGivenBack() async {
        make(evenScript(8), speak: { _ in throw Problem("止まりました") })
        var phase: DubSession.Phase?
        await session.begin()
        // 映像は、声を待つ間にも止まる。最後に止めたときの様子を見る
        func look() async {
            phase = session.phase
            stage.duringPause = look
        }
        stage.duringPause = look
        await play(30) { if case .failed = session.phase { return true } else { return false } }
        XCTAssertEqual(phase, .failed(Problem("止まりました")))
    }

    /// 映像を止めている間に続けられなくなっても、その後の処理で理由を消さない
    func testReasonSurvivesTheStepInProgress() async {
        make(evenScript(8), speak: { _ in throw Problem("止まりました") })
        await session.begin()
        stage.duringPause = { [unowned self] in
            for _ in 0..<200 where session.phase != .failed(Problem("止まりました")) { await Task.yield() }
        }
        await play(5)
        XCTAssertEqual(session.phase, .failed(Problem("止まりました")))
        XCTAssertTrue(session.wasPlaying, "やり直すと、映像も動かす")
    }

    func testStopsWithAReasonWhenNothingCanBeRead() async {
        make(evenScript(8), speak: { _ in throw Unreadable(Problem("この声では読めません", .chooseVoice)) })
        await session.begin()
        await play(30) { if case .failed = session.phase { return true } else { return session.phase == .finished } }
        guard case .failed(let problem) = session.phase else { return XCTFail("\(session.phase)") }
        XCTAssertEqual(problem.remedy, .chooseVoice)
        XCTAssertFalse(stage.isTaken, "元の音声に戻す")
    }

    func testChangingTheVoiceReadsTheLineAgain() async {
        make(evenScript())
        await session.begin()
        await play(4)
        let line = session.current
        session.change(speak: { Data("0.8 新\($0)".utf8) })
        await play(0.3)
        XCTAssertEqual(session.current, line)
        XCTAssertTrue(output.spoken.last!.hasPrefix("新"))
    }

    func testStoppingGivesTheSoundBack() async {
        make(evenScript())
        await session.begin()
        await play(2)
        await session.stop()
        XCTAssertFalse(stage.isTaken)
        XCTAssertFalse(output.playing)
        XCTAssertEqual(stage.rate, 1)
        XCTAssertTrue(stage.playing)
    }

    func testStaysQuietWhenStoppedWhileThePictureIsStartedAgain() async {
        make(evenScript(), speak: { Data("5 \($0)".utf8) })
        await session.begin()
        await play(1)
        stage.stuck = true
        stage.duringPause = { [unowned self] in await session.stop() }
        await play(4)
        XCTAssertFalse(stage.isTaken, "映像を再生し直す間に止めた")
        XCTAssertEqual(output.spoken.count, 1)
        XCTAssertFalse(output.playing)
        XCTAssertTrue(stage.playing)
    }

    func testLeavesWhenAnotherVideoOpens() async {
        make(evenScript())
        await session.begin()
        await play(2)
        stage.id = "other"
        await play(0.3)
        XCTAssertFalse(output.playing)
    }

    func testVoiceFinishesEvenIfTheVideoEndsFirst() async {
        stage.length = 5
        make(script([("短い", 0, 2), (String(repeating: "長", count: 60), 2, 5)]))
        await session.begin()
        await play(30) { session.phase == .finished }
        XCTAssertEqual(output.spoken.count, 2)
        XCTAssertGreaterThan(clock, 7)
    }

    func testLateVoiceDoesNotRestartAnEndedVideo() async {
        stage.length = 5
        stage.time = 3
        make(script([("最後の文です", 3, 5)]), speak: { text in
            try await Task.sleep(nanoseconds: 100_000_000)
            return Data("1.0 \(text)".utf8)
        })
        await session.begin()
        await play(0.1)
        stage.time = 5 // 声を待つ間に、映像が終わってしまった
        await play(0.5)
        try? await Task.sleep(nanoseconds: 200_000_000)
        await play(5) { session.phase == .finished }
        XCTAssertEqual(output.spoken.count, 1)
        XCTAssertEqual(stage.seeks, 0)
        await session.setPlaying(true) // 利用者が再生を押したら、最初から読む
        await play(1)
        XCTAssertEqual(stage.seeks, 1)
        XCTAssertNotEqual(session.phase, .finished)
    }
}
