import DubKit
import DubPlayer
import SwiftUI

enum SettingsTab: String { case translation, readings, engines, display }

struct SettingsView: View {
    @ObservedObject var controller: DubController
    @AppStorage("settingsTab") private var tab = SettingsTab.translation

    var body: some View {
        TabView(selection: $tab) {
            TranslationSettings().tabItem { Label("翻訳", systemImage: "character.bubble") }.tag(SettingsTab.translation)
            ReadingSettings(controller: controller).tabItem { Label("読み方", systemImage: "textformat") }.tag(SettingsTab.readings)
            EngineSettings(controller: controller).tabItem { Label("声のアプリ", systemImage: "waveform") }.tag(SettingsTab.engines)
            DisplaySettings().tabItem { Label("表示", systemImage: "circle.lefthalf.filled") }.tag(SettingsTab.display)
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 420)
    }
}

/// DeepLのAPIキー。
private struct TranslationSettings: View {
    private enum KeyState: Equatable {
        case checking, missing
        case registered(String)
        case failed(String)
    }

    @Local private var key = ""
    @Local private var state = KeyState.checking
    /// 保存してあるか。使えなくなったキーも、ここから消せるようにする
    @Local private var isStored = false

    var body: some View {
        Form {
            Section {
                LabeledContent("DeepLのAPIキー") {
                    switch state {
                    case .checking: ProgressView().controlSize(.small)
                    case .missing: Text("未登録")
                    case .registered(let usage): Label(usage, systemImage: "checkmark.circle")
                    case .failed(let message): Label(message, systemImage: "exclamationmark.triangle")
                    }
                }
                SecureField("新しいキー", text: $key, prompt: Text("ここに貼り付ける")).onSubmit(register)
                HStack {
                    Link("キーを取得する", destination: URL(string: "https://www.deepl.com/your-account/keys")!)
                    Spacer()
                    if isStored, state != .checking { Button("登録を消す", role: .destructive, action: delete) }
                    Button("確かめて登録", action: register).disabled(key.isEmpty || state == .checking)
                }
            } footer: {
                Text("""
                海外の動画を、DeepLで話し言葉の日本語に訳して読みます。登録しなければ、YouTubeの自動翻訳を読みます。
                キーはこのMacのキーチェーンに保存し、ターミナルの「vv yt」とも共用します。
                """)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { await check() }
    }

    private func check() async {
        let key = await DeepLKey.read()
        isStored = key != nil
        guard let key else {
            state = .missing
            return
        }
        do {
            let usage = try await DeepL(key: key).usage()
            state = .registered("登録済み（今月 \(usage.used.formatted()) / \(usage.limit.formatted())文字）")
        } catch { state = .failed(error.localizedDescription) }
    }

    private func register() {
        let text = key
        state = .checking
        Task {
            do {
                try await DeepLKey.save(text)
                key = ""
                await check()
            } catch { state = .failed(error.localizedDescription) }
        }
    }

    private func delete() {
        Task {
            await DeepLKey.delete()
            await check()
        }
    }
}

/// 自分で決める読み方。
private struct ReadingSettings: View {
    @ObservedObject var controller: DubController
    @Local private var word = ""
    @Local private var reading = ""

    var body: some View {
        Form {
            Section {
                TextField("書き方", text: $word, prompt: Text("例: shadcn"))
                TextField("読み方", text: $reading, prompt: Text("例: シャドシーエヌ")).onSubmit(add)
                HStack {
                    Spacer()
                    Button("加える", action: add).disabled(word.isEmpty || reading.isEmpty)
                }
            } footer: {
                Text("npmやKubernetesなど、VOICEVOXが読み間違える技術用語は、始めから直してあります。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !controller.readings.isEmpty {
                Section("加えた読み方") {
                    ForEach(controller.readings.sorted { $0.key < $1.key }, id: \.key) { word, reading in
                        LabeledContent(word) {
                            HStack {
                                Text(reading)
                                Button("消す", systemImage: "trash") { controller.readings[word] = nil }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
        }
    }

    private func add() {
        guard !word.isEmpty, !reading.isEmpty else { return }
        controller.readings[word] = reading
        word = ""
        reading = ""
    }
}

/// VOICEVOXとAivisSpeechの接続先。
private struct EngineSettings: View {
    @ObservedObject var controller: DubController

    var body: some View {
        Form {
            ForEach(EngineKind.allCases, id: \.self) { EngineSection(controller: controller, kind: $0) }
        }
    }

    private struct EngineSection: View {
        @ObservedObject var controller: DubController
        let kind: EngineKind
        @Local private var address = ""
        @Local private var isRunning: Bool?

        var body: some View {
            Section(kind.name) {
                LabeledContent("状態") {
                    switch isRunning {
                    case nil: ProgressView().controlSize(.small)
                    case true?: Label("起動しています", systemImage: "checkmark.circle")
                    case false?:
                        if kind.installedApp != nil {
                            Button("開く") { _ = kind.openInBackground() }
                        } else {
                            Link("入手する", destination: kind.website)
                        }
                    }
                }
                TextField("接続先", text: $address, prompt: Text(kind.defaultAddress.absoluteString))
                    .onSubmit { controller.setAddress(address, of: kind) }
            }
            .task {
                address = controller.address(of: kind).absoluteString
                while !Task.isCancelled {
                    isRunning = await controller.isRunning(kind)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
    }
}

/// 画面の明るさ。
private struct DisplaySettings: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic

    var body: some View {
        Form {
            Section {
                Picker("明るさ", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("YouTubeの画面も合わせるには、YouTubeのメニューの「デザイン」で「デバイスのテーマを使用する」を選びます。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: appearance) { _, new in new.apply() }
    }
}
