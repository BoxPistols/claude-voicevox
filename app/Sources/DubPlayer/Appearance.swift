#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 画面の明るさ。動画のページにも伝わり、YouTubeを「デバイスのテーマ」にしていれば一緒に変わる。
public enum Appearance: String, CaseIterable, Sendable {
    case automatic = "自動", light = "ライト", dark = "ダーク"

    /// 選んだ値の置き場所
    public static let key = "appearance"
    @MainActor public static func applySaved() {
        (UserDefaults.standard.string(forKey: key).flatMap(Appearance.init(rawValue:)) ?? .automatic).apply()
    }

    @MainActor public func apply() {
        #if os(macOS)
        NSApp.appearance = switch self {
        case .automatic: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        #else
        let style: UIUserInterfaceStyle = switch self {
        case .automatic: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.overrideUserInterfaceStyle = style }
        }
        #endif
    }
}
