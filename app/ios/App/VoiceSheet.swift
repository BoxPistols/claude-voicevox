import DeviceVoice
import DubKit
import DubPlayer
import SwiftUI

/// 今の声の話し方と、声の一覧。
struct VoiceSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: DubController
    @ObservedObject var store: VoiceStore
    @State private var query = ""

    private var groups: [VoiceGroup] {
        VoiceGroup.byPitch(VoicePack.voices.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) })
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty { current }
                ForEach(groups) { group in
                    Section(group.id) { ForEach(group.voices) { row($0) } }
                }
                if query.isEmpty {
                    Section {} footer: {
                        Text("取得する前に、[VOICEVOXの公式サイト](https://voicevox.hiroshiba.jp/)で見本を聴けます。")
                    }
                }
            }
            .searchable(text: $query, prompt: "声を探す")
            .overlay { if groups.isEmpty { ContentUnavailableView.search(text: query) } }
            // 一覧を下まで動かしていても、うまくいかなかったことが分かるようにする
            .safeAreaInset(edge: .bottom) {
                if let problem = store.problem ?? controller.sampleProblem {
                    Label(problem.message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.bar)
                }
            }
            .navigationTitle("声")
            .navigationBarTitleDisplayMode(.inline)
            .closable()
        }
        // 動画を見ながら調整できるよう、下半分だけに出す
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .onDisappear { store.problem = nil }
    }

    private var current: some View {
        Section {
            VoiceSets(controller: controller, model: model).separatorFromLeading()
            HStack {
                Text(controller.voice.name).font(.headline)
                Spacer()
                Button("試しに聴く", systemImage: "play.circle") { controller.playSample() }
                    .buttonStyle(.borderless)
                    .disabled(controller.isPlaying) // 動画を読む声と重なる
            }
            .separatorFromLeading()
            TuningSlider(name: "速さ", value: $controller.speed, range: DubController.speeds, scale: 10, format: "%.1f倍")
            TuningSlider(name: "高さ", value: $controller.tuning.pitch, range: Tuning.pitchRange, scale: 100, format: "%+.2f")
            TuningSlider(name: "抑揚", value: $controller.tuning.intonation, range: Tuning.intonationRange, scale: 10, format: "%.1f")
            TuningSlider(name: "間", value: $controller.tuning.pause, range: Tuning.pauseRange, scale: 10, format: "%.1f")
            Button("高さ、抑揚、間を元に戻す") { controller.tuning = Tuning() }
                .disabled(controller.tuning == Tuning())
        }
    }

    private func row(_ voice: Voice) -> some View {
        let isCurrent = voice.id == controller.voice.id
        return Button { model.choose(voice) } label: {
            HStack(spacing: 12) {
                Image(systemName: "checkmark").fontWeight(.semibold).opacity(isCurrent ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(voice.name)
                    if let pitch = voice.pitch { Text(verbatim: "\(pitch) Hz").font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if let pack = VoicePack.containing(voice) { delivery(of: pack) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .separatorFromLeading()
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// 声のデータの、取得の様子
    @ViewBuilder private func delivery(of pack: VoicePack) -> some View {
        if let download = store.downloads[pack.id] {
            ProgressView(download.progress).labelsHidden().frame(width: 64)
        } else if !store.stored.contains(pack.id) {
            Label(pack.size, systemImage: "arrow.down.circle").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private extension View {
    /// 行の下の線を、左端から引く。行の中にアイコン付きの文字があると、線はその文字の下からしか出ない
    func separatorFromLeading() -> some View { alignmentGuide(.listRowSeparatorLeading) { $0[.leading] } }
}

extension VoicePack {
    /// 「60 MB」
    var size: String { bytes.formatted(.byteCount(style: .file)) }
}

/// 保存した声。A〜Eを押すと、声と話し方と速さがまとめて切り替わる。
private struct VoiceSets: View {
    @ObservedObject var controller: DubController
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            ForEach(DubController.setNames, id: \.self) { name in
                let set = controller.sets[name], isCurrent = controller.currentSet == name
                Button { if let set { model.use(set) } } label: {
                    Text(name)
                        .fontWeight(.semibold)
                        .frame(width: 44, height: 44)
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : set == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .background(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 10))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(set == nil)
                .accessibilityLabel("\(name) \(set?.name ?? "空き")")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            Spacer(minLength: 0)
            SavingMenu(sets: controller.sets, controller: controller)
        }
    }
}

/// 今の声を残すメニュー。ControlBarのメニューと同じ理由で、controllerの変化を見張らせない。
/// 読んでいる間に開いても、文が進んだときに項目が作り直されない。
private struct SavingMenu: View {
    let sets: [String: VoiceSet]
    let controller: DubController

    var body: some View {
        Menu("保存") {
            ForEach(DubController.setNames, id: \.self) { name in
                Button(sets[name].map { "\(name)を置き換える（\($0.name)）" } ?? "\(name)に保存") { controller.save(as: name) }
            }
            if !sets.isEmpty {
                Divider()
                Menu("空にする") {
                    ForEach(sets.keys.sorted(), id: \.self) { name in
                        Button("\(name)（\(sets[name]?.name ?? "")）", role: .destructive) { controller.forget(name) }
                    }
                }
            }
        }
        .buttonStyle(.borderless)
        .frame(minHeight: 44)
        .accessibilityHint("今の声、話し方、速さに名前を付けて残します")
    }
}

private struct TuningSlider: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// 1を何段階に分けるか
    let scale: Double
    let format: String

    /// 目盛りの線を出さずに、きりのよい値へそろえる
    private var rounded: Binding<Double> {
        Binding { value } set: { value = ($0 * scale).rounded() / scale }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(name).frame(minWidth: 36, alignment: .leading).accessibilityHidden(true)
            Slider(value: rounded, in: range) { Text(name) }.accessibilityValue(String(format: format, value))
            Text(verbatim: String(format: format, value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
