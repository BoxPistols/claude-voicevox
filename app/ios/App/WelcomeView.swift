import DeviceVoice
import DubKit
import SwiftUI

/// 入れた後、初めて開いたときの画面。声のデータを取得する。
struct WelcomeView: View {
    let model: AppModel
    @ObservedObject var store: VoiceStore

    private let voice = Voice.standard
    private let pack = VoicePack.containing(.standard)!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("声替え").font(.largeTitle.bold())
                    Text("YouTubeの動画を、選んだ声で聴くアプリです。").foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 20) {
                    point("captions.bubble", "動画の字幕を、選んだ声で読み上げます。海外の動画は日本語に訳して読みます。")
                    point("iphone", "声はこのiPhoneの中で作ります。動画も音声も保存しません。")
                    point("slider.horizontal.3", "声の種類、速さ、高さ、抑揚を、聴きやすいように変えられます。")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("最初に取得する声").font(.subheadline).foregroundStyle(.secondary)
                    Text(voice.name).font(.headline)
                    Text("ほかの声は、後から選べます。").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { actions }
    }

    private func point(_ image: String, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: image).font(.title3).frame(width: 32) }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if let problem = store.problem { Label(problem.message, systemImage: "exclamationmark.triangle").font(.subheadline) }
            if let download = store.downloads[pack.id] {
                ProgressView(download.progress)
                Button("中止") { store.cancel(pack) }.frame(minHeight: 44)
            } else {
                VStack(spacing: 4) {
                    Text("取得すると、VOICEVOXと各キャラクターの利用規約に同意したことになります。").foregroundStyle(.secondary)
                    Link("利用規約を読む", destination: VoicePack.terms)
                }
                .font(.footnote)
                Button { start() } label: {
                    Text("声のデータを取得（\(pack.size)）").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                Button("後で") { model.isWelcoming = false }.frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func start() {
        Task {
            guard await store.download(pack) else { return }
            model.choose(voice)
            model.isWelcoming = false
        }
    }
}
