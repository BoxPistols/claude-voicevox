import DubKit
import SwiftUI
import UniformTypeIdentifiers

/// コピーした動画のURLを開く。言葉を入れると、YouTubeの中を探す。
struct AddressSheet: View {
    let model: AppModel
    @State private var address = ""
    @State private var isWrong = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("YouTubeのURLか、探す言葉", text: $address)
                        .focused($isFocused)
                        .submitLabel(.go)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { open() }
                    // このボタンなら、貼り付けの許可を聞かれない
                    PasteButton(supportedContentTypes: [.url, .plainText]) { providers in
                        Task { @MainActor in
                            if let video = await VideoLink.first(in: providers) { model.open(video) } else { isWrong = true }
                        }
                    }
                } footer: {
                    if isWrong { Label("YouTubeの動画のURLではありません", systemImage: "exclamationmark.triangle") }
                }
            }
            .navigationTitle("動画を開く")
            .navigationBarTitleDisplayMode(.inline)
            .closable()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("開く") { open() }.disabled(address.isEmpty) }
            }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium])
    }

    private func open() {
        if let video = VideoLink(address) {
            model.open(video)
        } else if let page = destination(for: address) {
            model.sheet = nil
            model.stage.open(page)
        } else {
            isWrong = !address.isEmpty
        }
    }
}
