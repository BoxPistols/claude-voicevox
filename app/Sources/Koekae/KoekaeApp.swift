import DubKit
import DubPlayer
import SwiftUI

@main struct KoekaeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("声替え", id: "main") {
            MainView(model: model, stage: model.stage, controller: model.controller)
                .frame(minWidth: 860, minHeight: 520)
                .onOpenURL { model.open(link: $0) }
                .onAppear {
                    delegate.controller = model.controller
                    Appearance.applySaved()
                }
        }
        .defaultSize(width: 1380, height: 840)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { MainCommands(model: model, stage: model.stage, controller: model.controller) }

        Settings { SettingsView(controller: model.controller) }
    }
}

@MainActor private final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: DubController?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        self.controller = nil
        Task {
            await controller.finish()
            sender.reply(toApplicationShouldTerminate: true)
        }
        // ページが応答しなくなっていても、1秒で終える
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// 画面をまたいで使うもの。
@MainActor final class AppModel: ObservableObject {
    let stage: WebStage
    let controller: DubController
    /// 入力欄に文字を入れられる状態にする合図
    @Published var addressRequests = 0

    init() {
        // 「-homePage URL」を付けて起動すると、最初に開くページを変えられる。動作確認で使う
        let home = UserDefaults.standard.string(forKey: "homePage").flatMap(URL.init(string:))
        stage = WebStage(home: home ?? URL(string: "https://www.youtube.com/")!)
        controller = DubController(stage: stage)
        stage.openOutside = { NSWorkspace.shared.open($0) }
        controller.openEngine = { $0.openInBackground() }
        controller.deepLKey = { await DeepLKey.read() }
        stage.openHome()
        controller.start()
    }

    /// 「koekae:動画のURL」で呼ばれたとき。ブラウザのブックマークから、見ている動画をここで開ける
    func open(link: URL) {
        guard let video = VideoLink(appLink: link) else { return }
        controller.isOn = true
        stage.open(video)
    }
}

struct MainCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var stage: WebStage
    @ObservedObject var controller: DubController

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("動画を開く…") { model.addressRequests += 1 }.keyboardShortcut("l")
        }
        CommandGroup(before: .toolbar) {
            Button("戻る") { stage.webView.goBack() }.keyboardShortcut("[").disabled(!stage.canGoBack)
            Button("進む") { stage.webView.goForward() }.keyboardShortcut("]").disabled(!stage.canGoForward)
            Button("再読み込み") { stage.reload() }.keyboardShortcut("r")
            Divider()
        }
        InspectorCommands()
        CommandMenu("再生") {
            Toggle("この声で聴く", isOn: $controller.isOn).keyboardShortcut("k")
            Divider()
            Group {
                Button(controller.isPlaying ? "一時停止" : "再生") { controller.togglePlaying() }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                Button("前の文") { controller.skip(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("次の文") { controller.skip(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            }
            .disabled(controller.script.isEmpty)
            Divider()
            ForEach(Array(DubController.setNames.enumerated()), id: \.element) { index, name in
                let set = controller.sets[name]
                Toggle("\(name)　\(set?.name ?? "空き")", isOn: Binding { controller.currentSet == name } set: { _ in
                    if let set { controller.use(set) }
                })
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                .disabled(set == nil)
            }
            Divider()
            Button("速くする") { controller.changeSpeed(by: 0.1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("遅くする") { controller.changeSpeed(by: -0.1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        CommandGroup(replacing: .help) {
            Link("使い方", destination: URL(string: "https://github.com/BoxPistols/claude-voicevox/blob/main/docs/app.md")!)
            Button("動作の記録をコピー") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(controller.journal.text, forType: .string)
            }
        }
    }
}
