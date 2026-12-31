import Foundation

/// 利用者に見せるエラー。何が起きたかと、次にできる操作を持つ。
public struct Problem: LocalizedError, Equatable, Sendable {
    public enum Remedy: Equatable, Sendable {
        case retry
        case openEngine(EngineKind)
        case chooseVoice
        case openTranslationSettings
    }
    public var message: String
    public var remedy: Remedy?

    public init(_ message: String, _ remedy: Remedy? = nil) {
        self.message = message
        self.remedy = remedy
    }

    public var errorDescription: String? { message }
}
