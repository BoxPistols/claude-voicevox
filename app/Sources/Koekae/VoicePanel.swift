import DubKit
import DubPlayer
import SwiftUI

/// 今の声の話し方と、声の一覧。
struct VoicePanel: View {
    @ObservedObject var controller: DubController
    @Local private var query = ""

    private var groups: [VoiceGroup] {
        VoiceGroup.byPitch(controller.voices.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) })
    }

    private var selection: Binding<Voice.ID?> {
        Binding { controller.voice.id } set: { id in
            if let voice = controller.voices.first(where: { $0.id == id }) { controller.voice = voice }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                VoiceSets(controller: controller)
                HStack(alignment: .firstTextBaseline) {
                    Text(controller.voice.name).font(.title3.weight(.semibold))
                    Spacer()
                    Button("試しに聴く", systemImage: "play.circle") { controller.playSample() }
                        .disabled(controller.isPlaying) // 動画を読む声と重なる
                }
                if let problem = controller.sampleProblem {
                    HStack {
                        Label(problem.message, systemImage: "exclamationmark.triangle").font(.callout)
                        Spacer()
                        if case .openEngine(let kind) = problem.remedy, kind.installedApp != nil {
                            Button("\(kind.name)を開く") { open(kind) }
                        }
                    }
                }
                TuningSlider(name: "速さ", value: $controller.speed, range: DubController.speeds, step: 0.1, format: "%.1f倍")
                TuningSlider(name: "高さ", value: $controller.tuning.pitch, range: Tuning.pitchRange, step: 0.01, format: "%+.2f")
                TuningSlider(name: "抑揚", value: $controller.tuning.intonation, range: Tuning.intonationRange, step: 0.1, format: "%.1f")
                TuningSlider(name: "間", value: $controller.tuning.pause, range: Tuning.pauseRange, step: 0.1, format: "%.1f")
                if controller.voice.engine == .aivis {
                    Text("AivisSpeechの声では、「抑揚」は感情の強さになり（「ノーマル」の声では効きません）、「間」は文と文の間だけに効きます。「高さ」を変えると音質が下がります。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(controller.voice.credit).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer()
                    Button("元に戻す") { controller.tuning = Tuning() }
                        .disabled(controller.tuning == Tuning())
                        .help("高さ、抑揚、間を元の値に戻す")
                }
            }
            .padding(16)
            Divider()
            if controller.voices.isEmpty { empty } else { list }
        }
        .task { await controller.loadVoices() } // 後から開いたアプリの声も並べる
    }

    private var list: some View {
        VStack(spacing: 0) {
            TextField("声を探す", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(12)
            ScrollViewReader { reader in
                List(selection: selection) {
                    ForEach(groups) { group in
                        Section(group.id) {
                            ForEach(group.voices) { voice in
                                HStack {
                                    Text(voice.name)
                                    Spacer()
                                    if let pitch = voice.pitch {
                                        Text("\(pitch) Hz").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .onAppear { reader.scrollTo(controller.voice.id, anchor: .center) }
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("声の一覧がありません", systemImage: "person.wave.2")
        } description: {
            Text("VOICEVOXかAivisSpeechを開くと、声が並びます。")
        } actions: {
            ForEach(EngineKind.allCases, id: \.self) { kind in
                if kind.installedApp != nil { Button("\(kind.name)を開く") { open(kind) } }
            }
            Button("一覧を読み直す") { Task { await controller.loadVoices() } }
        }
    }

    private func open(_ kind: EngineKind) {
        _ = kind.openInBackground()
        Task {
            for _ in 0..<60 where !controller.voices.contains(where: { $0.engine == kind }) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await controller.loadVoices()
            }
        }
    }
}

/// 保存した声。A〜Eを押すと、声と話し方と速さがまとめて切り替わる。
private struct VoiceSets: View {
    @ObservedObject var controller: DubController

    var body: some View {
        HStack(spacing: 6) {
            ForEach(DubController.setNames, id: \.self) { name in
                let set = controller.sets[name], isCurrent = controller.currentSet == name
                Button { if let set { controller.use(set) } } label: {
                    Text(name)
                        .fontWeight(.semibold)
                        .frame(width: 30, height: 26)
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : set == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .background(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(set == nil)
                .help(set?.name ?? "空き。「保存」で、今の声を残せます")
                .accessibilityLabel("\(name) \(set?.name ?? "空き")")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            Spacer(minLength: 0)
            saving
        }
    }

    private var saving: some View {
        Menu("保存") {
            ForEach(DubController.setNames, id: \.self) { name in
                Button(controller.sets[name].map { "\(name)を置き換える（\($0.name)）" } ?? "\(name)に保存") { controller.save(as: name) }
            }
            if !controller.sets.isEmpty {
                Divider()
                Menu("空にする") {
                    ForEach(controller.sets.keys.sorted(), id: \.self) { name in
                        Button("\(name)（\(controller.sets[name]?.name ?? "")）", role: .destructive) { controller.forget(name) }
                    }
                }
            }
        }
        .fixedSize()
        .help("今の声、話し方、速さに名前を付けて残す")
    }
}

private struct TuningSlider: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: String

    var body: some View {
        HStack(spacing: 10) {
            Text(name).frame(width: 34, alignment: .leading)
            Slider(value: $value, in: range) { Text(name) }.labelsHidden()
            Text(String(format: format, value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
        }
        .onChange(of: value) { _, new in
            // 目盛りの線を出さずに、きりのよい値へそろえる
            let scale = (1 / step).rounded(), rounded = (new * scale).rounded() / scale
            if abs(rounded - new) > 1e-9 { value = rounded }
        }
    }
}
