import DubKit
import DubPlayer
import SwiftUI
import WebKit

/// 上に動画のページ、下に操作。
struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var stage: WebStage
    @ObservedObject var controller: DubController

    var body: some View {
        VStack(spacing: 0) {
            WebPage(webView: stage.webView)
                .overlay { if stage.loadingFailed { offline } }
                .overlay(alignment: .top) { if let progress = stage.progress { ProgressView(value: progress).progressViewStyle(.linear) } }
            Divider()
            ControlBar(model: model, stage: stage, controller: controller)
        }
        .ignoresSafeArea(.keyboard) // 動画を探す間、操作の帯はキーボードの後ろに隠す
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .voice: VoiceSheet(model: model, controller: controller, store: model.store)
            case .script: ScriptSheet(controller: controller)
            case .address: AddressSheet(model: model)
            case .settings: SettingsSheet(controller: controller, store: model.store)
            case .translation: NavigationStack { TranslationSettings().closable() }
            }
        }
        .fullScreenCover(isPresented: $model.isWelcoming) { WelcomeView(model: model, store: model.store) }
    }

    private var offline: some View {
        ContentUnavailableView {
            Label("ページを開けません", systemImage: "wifi.slash")
        } description: {
            Text("ネットワークにつながっているか確かめてください。\n\(stage.loadingProblem ?? "")")
        } actions: {
            Button("もう一度開く") { stage.reload() }
        }
        .background(.background)
    }
}

private struct WebPage: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

extension View {
    /// 下から出した画面に「閉じる」を付ける。
    func closable() -> some View { modifier(Closable()) }
}

private struct Closable: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
    }
}
