import DubPlayer
import SwiftUI

@main struct KoekaePhoneApp: App {
    /// 部品の試験では、このアプリを入れ物としてだけ使う
    private let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if isTestHost { Color.clear } else { RootView() }
        }
    }
}

private struct RootView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        MainView(model: model, stage: model.stage, controller: model.controller)
            .onOpenURL { model.open(link: $0) }
            .onAppear { Appearance.applySaved() }
    }
}
