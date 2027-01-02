import DeviceVoice
import DubKit
import DubPlayer
import SwiftUI
import UIKit

struct SettingsSheet: View {
    @ObservedObject var controller: DubController
    @ObservedObject var store: VoiceStore
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic
    @State private var hasCopied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink("翻訳（DeepL）") { TranslationSettings() }
                    NavigationLink("読み方") { ReadingSettings(controller: controller) }
                    NavigationLink { VoiceDataSettings(controller: controller, store: store) } label: {
                        LabeledContent("声のデータ", value: store.bytes.formatted(.byteCount(style: .file)))
                    }
                }
                Section {
                    Picker("明るさ", selection: $appearance) {
                        ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("明るさ")
                } footer: {
                    Text("YouTubeの画面も合わせるには、YouTubeの設定の「デザイン」で「デバイスのテーマを使用する」を選びます。")
                }
                Section {
                    if let expiry = Expiry.text { LabeledContent("開ける期限", value: expiry) }
                    Link("使い方", destination: URL(string: "https://github.com/BoxPistols/claude-voicevox/blob/main/docs/iphone.md")!)
                    NavigationLink("クレジットと規約") { Credits(voice: controller.voice) }
                    Button(hasCopied ? "コピーしました" : "動作の記録をコピー") {
                        UIPasteboard.general.string = controller.journal.text
                        hasCopied = true
                    }
                } header: {
                    Text("このアプリ")
                } footer: {
                    if Expiry.text != nil { Text("期限を過ぎたら、Macで同じ手順をもう一度行うと、続きから使えます。") }
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .closable()
        }
        .onChange(of: appearance) { _, new in new.apply() }
    }
}

/// DeepLのAPIキー。
struct TranslationSettings: View {
    private enum KeyState: Equatable {
        case checking, missing
        case registered(String)
        case failed(String)
    }

    @State private var key = ""
    @State private var state = KeyState.checking
    /// 保存してあるか。使えなくなったキーも、ここから消せるようにする
    @State private var isStored = false

    var body: some View {
        Form {
            Section("今の状態") {
                switch state {
                case .checking: ProgressView()
                case .missing: Text("未登録です。YouTubeの自動翻訳を読みます")
                case .registered(let usage): Label(usage, systemImage: "checkmark.circle")
                case .failed(let message): Label(message, systemImage: "exclamationmark.triangle")
                }
                if isStored, state != .checking {
                    Button("登録を消す", role: .destructive) {
                        DeepLKey.delete()
                        Task { await check() }
                    }
                }
            }
            Section {
                SecureField("APIキーを貼り付ける", text: $key).submitLabel(.done).onSubmit { register() }
                Button("確かめて登録") { register() }.disabled(key.isEmpty || state == .checking)
                Link("キーを取得する", destination: URL(string: "https://www.deepl.com/your-account/keys")!)
            } footer: {
                Text("海外の動画を、DeepLで話し言葉の日本語に訳して読みます。キーはこのiPhoneのキーチェーンに保存します。")
            }
        }
        .navigationTitle("翻訳（DeepL）")
        .navigationBarTitleDisplayMode(.inline)
        .task { await check() }
    }

    private func check() async {
        let key = await inBackground { DeepLKey.read() }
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
}

/// 自分で決める読み方。
private struct ReadingSettings: View {
    @ObservedObject var controller: DubController
    @State private var word = ""
    @State private var reading = ""

    private var words: [String] { controller.readings.keys.sorted() }

    var body: some View {
        Form {
            Section {
                TextField("書き方（例: shadcn）", text: $word).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("読み方（例: シャドシーエヌ）", text: $reading)
                Button("加える") {
                    controller.readings[word] = reading
                    word = ""
                    reading = ""
                }
                .disabled(word.isEmpty || reading.isEmpty)
            } footer: {
                Text("npmやKubernetesなど、読み間違えやすい技術用語は、始めから直してあります。")
            }
            if !words.isEmpty {
                Section("加えた読み方") {
                    ForEach(words, id: \.self) { LabeledContent($0, value: controller.readings[$0] ?? "") }
                        .onDelete { $0.map { words[$0] }.forEach { controller.readings[$0] = nil } }
                }
            }
        }
        .navigationTitle("読み方")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !words.isEmpty { EditButton() } }
    }
}

/// 取得した声のデータ。
private struct VoiceDataSettings: View {
    @ObservedObject var controller: DubController
    @ObservedObject var store: VoiceStore

    private var packs: [VoicePack] { VoicePack.all.filter { store.stored.contains($0.id) } }

    var body: some View {
        List {
            Section {
                ForEach(packs) { pack in
                    LabeledContent(pack.speakers, value: pack.size)
                }
                .onDelete { indexes in
                    let removed = indexes.map { packs[$0] }
                    removed.forEach { store.remove($0) }
                    Task { await controller.loadVoices() }
                }
            } footer: {
                if !packs.isEmpty { Text("消した声は、選び直すと、もう一度取得します。") }
            }
        }
        .overlay { if packs.isEmpty { ContentUnavailableView("取得した声はありません", systemImage: "person.wave.2") } }
        .navigationTitle("声のデータ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !packs.isEmpty { EditButton() } }
    }
}

private extension VoicePack {
    /// 入っている声の、話者の名前
    var speakers: String {
        voices.map(\.speaker).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: "、")
    }
}

private struct Credits: View {
    let voice: Voice

    var body: some View {
        Form {
            Section {
                Text(voice.credit).textSelection(.enabled)
                Link("声のデータの利用規約", destination: VoicePack.terms)
            } header: {
                Text("今の声")
            } footer: {
                Text("このアプリは、自分で聴くためのものです。作った声を公開するときは、この表記が必要です。元の動画の権利は、その作者にあります。")
            }
            Section("使っている部品") {
                Link("VOICEVOX CORE（MIT）", destination: URL(string: "https://github.com/VOICEVOX/voicevox_core")!)
                Link("VOICEVOX ONNX Runtime", destination: URL(string: "https://github.com/VOICEVOX/onnxruntime-builder")!)
                Link("kanalizer（MIT）", destination: URL(string: "https://github.com/VOICEVOX/kanalizer")!)
                Link("Open JTalkの辞書（BSD）", destination: URL(string: "https://github.com/r9y9/open_jtalk")!)
            }
        }
        .navigationTitle("クレジットと規約")
        .navigationBarTitleDisplayMode(.inline)
    }
}
