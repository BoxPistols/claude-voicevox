import DubKit
import DubPlayer
import SwiftUI

/// 画面の下の操作。左から、声の切り替え、文の移動、今の様子、声と速さ。
struct ControlBar: View {
    @ObservedObject var controller: DubController
    let showVoices: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Toggle("この声で聴く", isOn: $controller.isOn)
                .toggleStyle(.switch)
                .help("入れると、開いた動画を選んだ声で読みます（⌘K）")

            HStack(spacing: 4) {
                Button("前の文", systemImage: "backward.end.fill") { controller.skip(-1) }
                Button(controller.isPlaying ? "一時停止" : "再生", systemImage: controller.isPlaying ? "pause.fill" : "play.fill") {
                    controller.togglePlaying()
                }
                .frame(width: 32)
                Button("次の文", systemImage: "forward.end.fill") { controller.skip(1) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .imageScale(.large)
            .disabled(controller.script.isEmpty)

            StatusLine(controller: controller)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(controller.voice.name, systemImage: "person.wave.2", action: showVoices)
                .help("声を選ぶ")
            Picker("速さ", selection: $controller.speed) {
                ForEach(Array(stride(from: 8, through: 20, by: 1)), id: \.self) { step in
                    Text(verbatim: String(format: "%.1f倍", Double(step) / 10)).tag(Double(step) / 10)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("話す速さ。映像も声に合わせて速くなります")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}

/// 今していることを1行で伝える。止まったときは、次にできる操作も出す。
private struct StatusLine: View {
    @ObservedObject var controller: DubController
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.translation

    var body: some View {
        switch controller.status {
        case .off: quiet("元の音声で再生します")
        case .waiting: quiet("動画を開くと、この声で読みます")
        case .startingEngine(let kind): busy("\(kind.name)を起動しています")
        case .loading: busy("字幕を読み込んでいます")
        case .running(let phase): running(phase)
        case .failed(let problem): failed(problem)
        }
    }

    @ViewBuilder private func running(_ phase: DubSession.Phase) -> some View {
        switch phase {
        case .translating: busy("訳しています")
        case .synthesizing: busy("声を作っています")
        case .speaking: Text(currentText).lineLimit(2).textSelection(.enabled)
        case .silent: quiet("話していない場面です")
        case .paused: quiet("一時停止しています")
        case .advert: quiet("広告の間は、元の音声で流します")
        case .finished: quiet("最後まで読みました")
        case .failed(let problem): failed(problem)
        }
    }

    private var currentText: String {
        guard let id = controller.current, let lines = controller.script[id.passage].lines else { return "" }
        return lines[id.index].text
    }

    private func quiet(_ text: String) -> some View { Text(text).foregroundStyle(.secondary) }

    private func busy(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            quiet(text)
        }
    }

    private func failed(_ problem: Problem) -> some View {
        HStack(spacing: 10) {
            Label(problem.message, systemImage: "exclamationmark.triangle").lineLimit(2)
            switch problem.remedy {
            case .retry?:
                Button("もう一度") { controller.retry() }
            case .openEngine(let kind)?:
                if kind.installedApp != nil {
                    Button("\(kind.name)を開く") { controller.retry() }
                } else {
                    Link("\(kind.name)を入手する", destination: kind.website)
                }
            case .openTranslationSettings?:
                Button("翻訳の設定を開く") {
                    settingsTab = .translation
                    openSettings()
                }
            case nil:
                EmptyView()
            }
        }
    }
}
