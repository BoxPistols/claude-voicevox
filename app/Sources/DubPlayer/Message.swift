import DubKit

extension DubController {
    /// 今の様子を伝える1行。
    public enum Message: Equatable {
        case note(String)
        /// 待っている間
        case busy(String)
        /// 読んでいる文
        case line(String)
        case problem(Problem)
    }

    public var message: Message {
        switch status {
        case .off: .note("元の音声で再生します")
        case .waiting: .note("動画を開くと、この声で読みます")
        case .startingEngine(let kind): .busy("\(kind.name)を起動しています")
        case .loading: .busy("字幕を読み込んでいます")
        case .running(.translating): .busy("訳しています")
        case .running(.synthesizing): .busy("声を作っています")
        case .running(.speaking): .line(currentText)
        case .running(.silent): .note("話していない場面です")
        case .running(.stalled): .busy("動画の読み込みを待っています")
        case .running(.paused): .note("一時停止しています")
        case .running(.advert): .note("広告の間は、元の音声で流します")
        case .running(.finished): .note("最後まで読みました")
        case .running(.failed(let problem)), .failed(let problem): .problem(problem)
        }
    }

    private var currentText: String {
        guard let id = current, let lines = script[id.passage].lines else { return "" }
        return lines[id.index].text
    }
}
