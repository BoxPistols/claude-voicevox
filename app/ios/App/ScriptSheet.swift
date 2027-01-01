import DubKit
import DubPlayer
import SwiftUI

/// 読み上げる文の一覧。文を押すと、そこから読む。
struct ScriptSheet: View {
    @ObservedObject var controller: DubController
    /// 自分で台本を見ている間は、読んでいる文へ勝手に動かさない
    @State private var isBrowsing = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { list in
                List {
                    Section {
                        ForEach(controller.rows) { row in line(row) }
                    } header: {
                        if let source = controller.source { Label(source, systemImage: "captions.bubble") }
                    }
                }
                .listStyle(.plain)
                .modifier(TouchObserver(isTouched: $isBrowsing))
                .overlay(alignment: .bottom) {
                    if isBrowsing, controller.current != nil {
                        Button("読んでいる文へ戻る", systemImage: "arrow.down.to.line") {
                            isBrowsing = false
                            withAnimation { follow(list) }
                        }
                        .buttonStyle(.borderedProminent)
                        .padding()
                    }
                }
                .onAppear { follow(list) }
                .onChange(of: controller.current) { if !isBrowsing { withAnimation { follow(list) } } }
            }
            .overlay {
                if controller.script.isEmpty {
                    ContentUnavailableView("台本はまだありません", systemImage: "text.quote",
                                           description: Text("「この声で聴く」を入れて動画を開くと、読む文がここに並びます。"))
                }
            }
            .navigationTitle("台本")
            .navigationBarTitleDisplayMode(.inline)
            .closable()
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private func follow(_ list: ScrollViewProxy) {
        if let id = controller.current { list.scrollTo(id, anchor: .center) }
    }

    private func line(_ row: ScriptRow) -> some View {
        let isCurrent = row.id == controller.current
        return Button {
            isBrowsing = false
            controller.jump(to: row.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(row.clock).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Text(row.text)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(row.isReady ? .primary : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(isCurrent ? Color(.secondarySystemFill) : nil)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityHint(row.isReady ? "ここから読みます" : "訳してから、ここから読みます")
    }
}

/// 指で動かし始めたことを伝える。
private struct TouchObserver: ViewModifier {
    @Binding var isTouched: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollPhaseChange { _, phase in if phase == .interacting { isTouched = true } }
        } else { // iOS 17には、動かし始めを知らせる仕組みが無い
            content.simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { _ in isTouched = true })
        }
    }
}
