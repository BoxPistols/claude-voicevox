import AppKit
import DubKit

/// 声を作るアプリの場所。
extension EngineKind {
    var installedApp: URL? {
        [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
            .map { $0.appendingPathComponent(name + ".app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    var website: URL {
        URL(string: self == .voicevox ? "https://voicevox.hiroshiba.jp/" : "https://aivis-project.com/")!
    }

    /// 今の画面の後ろで開く。入っていなければfalse
    @MainActor func openInBackground() -> Bool {
        guard let app = installedApp else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        return true
    }
}
