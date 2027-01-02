import DubKit
import DubPlayer
import SwiftUI
import UniformTypeIdentifiers

/// 画面の下の操作。動画を読んでいないときは1行だけにして、ページを広く見せる。
struct ControlBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var stage: WebStage
    @ObservedObject var controller: DubController
    @Environment(\.verticalSizeClass) private var height

    private var isReading: Bool { !controller.script.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.copied != .nothing { pasting }
            if height == .compact { // 横向き
                HStack(spacing: 12) {
                    summary
                    if isReading {
                        moving
                        speed
                    }
                    listening
                    more
                }
            } else if isReading {
                HStack(spacing: 12) {
                    summary
                    listening
                }
                HStack(spacing: 0) {
                    voice
                    moving
                    speed
                    more
                }
            } else {
                if let notice = Expiry.notice { Label(notice, systemImage: "clock").font(.subheadline) }
                HStack(spacing: 12) {
                    summary
                    listening
                    more
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// ほかのアプリでURLをコピーして戻ってきたとき
    private var pasting: some View {
        HStack(spacing: 8) {
            Label(model.copied == .link ? "コピーしたURLを開く" : "YouTubeの動画ではありません", systemImage: "link")
                .frame(maxWidth: .infinity, alignment: .leading)
            // このボタンなら、貼り付けの許可を聞かれない
            if model.copied == .link { PasteButton(supportedContentTypes: [.url, .plainText]) { model.paste($0) } }
            IconButton(name: "閉じる", image: "xmark") { model.copied = .nothing }
        }
    }

    /// 左側。読んでいないときは選んである声を、それ以外は今の様子を出す
    @ViewBuilder private var summary: some View {
        switch controller.status {
        case .off, .waiting:
            Button { model.sheet = .voice } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text("この声で聴く")
                    HStack(spacing: 4) {
                        Text(controller.voice.name)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("声を選びます")
        default:
            StatusLine(model: model, controller: controller)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    private var listening: some View {
        Toggle("この声で聴く", isOn: $controller.isOn).labelsHidden()
    }

    private var voice: some View {
        Button { model.sheet = .voice } label: {
            Label(controller.voice.speaker, systemImage: "person.wave.2")
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
        }
        .accessibilityHint("声を選びます")
    }

    private var moving: some View {
        HStack(spacing: 0) {
            IconButton(name: "前の文", image: "backward.end.fill") { controller.skip(-1) }
            IconButton(name: controller.isPlaying ? "一時停止" : "再生", image: controller.isPlaying ? "pause.fill" : "play.fill",
                       font: .title2) { controller.togglePlaying() }
            IconButton(name: "次の文", image: "forward.end.fill") { controller.skip(1) }
        }
    }

    private var speed: some View { SpeedMenu(speed: controller.speed, controller: controller) }
    private var more: some View {
        MoreMenu(isReading: isReading, canGoBack: stage.canGoBack, sets: controller.sets, currentSet: controller.currentSet, model: model, stage: stage)
    }
}

// 操作の欄は、文が進むたびに描き直される。開いているメニューの項目まで作り直されると、押しても選べないことがある。
// そのためメニューは別の部品にして、model、stage、controllerの変化を見張らせず、渡した値が変わったときだけ描き直す。

private struct SpeedMenu: View {
    let speed: Double
    let controller: DubController

    var body: some View {
        Menu {
            Picker("速さ", selection: Binding(get: { controller.speed }, set: { controller.speed = $0 })) {
                ForEach(Array(stride(from: 20, through: 8, by: -1)), id: \.self) { step in
                    Text(verbatim: String(format: "%.1f倍", Double(step) / 10)).tag(Double(step) / 10)
                }
            }
        } label: {
            Text(verbatim: String(format: "%.1f倍", speed))
                .monospacedDigit()
                .frame(minWidth: 56, minHeight: 44)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("速さ")
        .accessibilityValue(String(format: "%.1f倍", speed))
    }
}

private struct MoreMenu: View {
    let isReading: Bool
    let canGoBack: Bool
    let sets: [String: VoiceSet]
    let currentSet: String?
    let model: AppModel
    let stage: WebStage

    var body: some View {
        Menu {
            // 動画を見ながら、2回押すだけで替えられるようにする
            ForEach(sets.keys.sorted(), id: \.self) { name in
                if let set = sets[name] {
                    Toggle("\(name) \(set.name)", isOn: Binding(get: { currentSet == name }, set: { _ in model.use(set) }))
                }
            }
            if !sets.isEmpty { Divider() }
            Button("声を選ぶ", systemImage: "person.wave.2") { model.sheet = .voice }
            Button("台本", systemImage: "text.quote") { model.sheet = .script }.disabled(!isReading)
            Divider()
            Button("前のページに戻る", systemImage: "chevron.backward") { stage.webView.goBack() }.disabled(!canGoBack)
            Button("再読み込み", systemImage: "arrow.clockwise") { stage.reload() }
            Button("YouTubeの最初のページ", systemImage: "house") { stage.openHome() }
            Button("コピーしたURLを開く", systemImage: "link") { model.sheet = .address }
            Divider()
            Button("設定", systemImage: "gearshape") { model.sheet = .settings }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44).contentShape(.rect)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("メニュー")
    }
}

/// 指で押しやすい大きさのボタン。
private struct IconButton: View {
    let name: String
    let image: String
    var font = Font.body
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: image).font(font).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(name)
    }
}

/// 今していることを伝える。止まったときは、次にできる操作も出す。
private struct StatusLine: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: DubController

    var body: some View {
        switch controller.message {
        case .note(let text):
            Text(text).foregroundStyle(.secondary)
        case .busy(let text):
            HStack(spacing: 8) {
                ProgressView()
                Text(text).foregroundStyle(.secondary)
            }
        case .line(let text):
            Button { model.sheet = .script } label: {
                Text(text)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("台本を開きます")
            .accessibilityIdentifier("line") // 試験で使う
        case .problem(let problem):
            VStack(alignment: .leading, spacing: 4) {
                Label(problem.message, systemImage: "exclamationmark.triangle")
                remedy(for: problem)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func remedy(for problem: Problem) -> some View {
        switch problem.remedy {
        case .retry?: Button("もう一度") { controller.retry() }
        case .chooseVoice?: Button("声を選ぶ") { model.sheet = .voice }
        case .openTranslationSettings?: Button("翻訳の設定を開く") { model.sheet = .translation }
        case .openEngine?, nil: EmptyView()
        }
    }
}
