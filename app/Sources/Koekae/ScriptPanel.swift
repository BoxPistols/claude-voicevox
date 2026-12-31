import DubKit
import DubPlayer
import SwiftUI

/// 読み上げる文の一覧。文を押すと、そこから読む。
struct ScriptPanel: View {
    @ObservedObject var controller: DubController
    @Local private var isBrowsing = false

    private struct Row: Identifiable {
        var id: LineID
        var start: Double
        var text: String
        var isReady: Bool
    }

    private var rows: [Row] {
        controller.script.flatMap { passage in
            passage.lines?.map { Row(id: $0.id, start: $0.start, text: $0.text, isReady: true) }
                ?? [Row(id: LineID(passage.id, 0), start: passage.start, text: passage.source ?? "", isReady: false)]
        }
    }

    private var selection: Binding<LineID?> {
        Binding { controller.current } set: { id in
            if let id, id != controller.current { controller.jump(to: id) }
        }
    }

    var body: some View {
        if controller.script.isEmpty {
            ContentUnavailableView("台本はまだありません", systemImage: "text.quote", description: Text(
                controller.isOn ? "動画を開くと、読む文がここに並びます。文を押すと、そこから読みます。"
                    : "「この声で聴く」を入れて動画を開くと、読む文がここに並びます。"))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let source = controller.source {
                    Label(source, systemImage: "captions.bubble")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                ScrollViewReader { list in
                    List(rows, selection: selection) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(clock(row.start))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 38, alignment: .trailing)
                            Text(row.text)
                                .foregroundStyle(row.isReady ? .primary : .secondary)
                        }
                        .padding(.vertical, 3)
                        .help(row.isReady ? "ここから読む" : "まだ訳していません。押すと、訳してここから読みます")
                    }
                    // 自分で台本を見ている間は、読んでいる文へ勝手に動かさない
                    .onHover { isBrowsing = $0 }
                    .onChange(of: controller.current) { _, id in
                        if let id, !isBrowsing { withAnimation { list.scrollTo(id, anchor: .center) } }
                    }
                }
            }
        }
    }

    private func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
