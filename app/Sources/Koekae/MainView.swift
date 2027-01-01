import DubKit
import DubPlayer
import SwiftUI
import WebKit

/// 左に動画のページ、右に台本と声、下に操作。
struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var stage: WebStage
    @ObservedObject var controller: DubController

    @AppStorage("showsPanel") private var showsPanel = true
    @AppStorage("panel") private var panel = Panel.script
    @Local private var address = ""
    @Local private var addressIsWrong = false
    @FocusState private var addressIsFocused: Bool

    var body: some View {
        // 上のボタンの並びは、NavigationStackに入れないとmacOS 15で崩れる
        NavigationStack {
            VStack(spacing: 0) {
                WebPage(webView: stage.webView)
                    .overlay { if stage.loadingFailed { offline } }
                    .overlay(alignment: .top) { if let progress = stage.progress { ProgressView(value: progress).progressViewStyle(.linear) } }
                Divider()
                ControlBar(controller: controller) {
                    panel = .voice
                    showsPanel = true
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button("戻る", systemImage: "chevron.left") { stage.webView.goBack() }.disabled(!stage.canGoBack)
                    Button("進む", systemImage: "chevron.right") { stage.webView.goForward() }.disabled(!stage.canGoForward)
                    Button("再読み込み", systemImage: "arrow.clockwise") { stage.reload() }
                }
                ToolbarItem(placement: .principal) { addressField }
            }
        }
        .inspector(isPresented: $showsPanel) {
            PanelView(controller: controller, panel: $panel)
                .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
                .toolbar {
                    Spacer()
                    Button("台本と声", systemImage: "sidebar.right") { showsPanel.toggle() }
                        .help("台本と声のパネルを出す・しまう")
                }
        }
        .onChange(of: model.addressRequests) { addressIsFocused = true }
    }

    private var addressField: some View {
        TextField("YouTubeのURLを貼るか、言葉で探す", text: $address)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 200, idealWidth: 320, maxWidth: 640)
            .focused($addressIsFocused)
            .onSubmit {
                guard let url = destination(for: address) else {
                    addressIsWrong = !address.isEmpty
                    return
                }
                stage.open(url)
                address = ""
                addressIsFocused = false
            }
            .popover(isPresented: $addressIsWrong) {
                Text("開けるのはYouTubeのページだけです").padding()
            }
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

/// 動画のページ。
///
/// SwiftUIにじかに渡すと、動画を全画面にしたとき白くなる版のmacOSがある (WebKitの不具合300660)。間に1枚はさんで避ける。
private struct WebPage: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        return container
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

enum Panel: String, CaseIterable {
    case script = "台本", voice = "声"
}

private struct PanelView: View {
    @ObservedObject var controller: DubController
    @Binding var panel: Panel

    var body: some View {
        VStack(spacing: 0) {
            Picker("表示", selection: $panel) {
                ForEach(Panel.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            Divider()
            Group {
                switch panel {
                case .script: ScriptPanel(controller: controller)
                case .voice: VoicePanel(controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
