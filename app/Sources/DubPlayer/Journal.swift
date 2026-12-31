import Foundation

/// うまく動かないときに、原因を調べるための記録。題名、URL、APIキーは書かない。
@MainActor public final class Journal {
    private var lines: [String] = []

    public init() {}

    public func note(_ text: String) {
        NSLog("確認: %@", text) // 確認中だけ
        lines.append(Date().formatted(date: .omitted, time: .standard) + "  " + text)
        if lines.count > 300 { lines.removeFirst(100) }
    }

    public var text: String {
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return (["声替え \(version) / \(system)"] + lines).joined(separator: "\n")
    }
}
