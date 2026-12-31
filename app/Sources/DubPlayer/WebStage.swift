import Combine
import DubKit
import Foundation
import WebKit

/// 開いている動画の情報。
public struct Video: Equatable, Decodable, Sendable {
    public var id: String
    public var title: String
    public var isLive: Bool
    /// ログインや年齢の確認が要る動画ではfalse
    public var isPlayable: Bool
    /// 自動で吹き替えられた動画の、元の言語。分からなければnil
    public var originalLanguage: String?
    public var tracks: [CaptionTrack]
}

/// YouTubeのページを表示して、その中の再生プレーヤーを操作する。
///
/// 広告も画面の作りもそのままにして、消音、速さ、再生位置だけを動かす。
@MainActor public final class WebStage: NSObject, ObservableObject, VideoStage {
    public let webView: WKWebView
    @Published public private(set) var canGoBack = false
    @Published public private(set) var canGoForward = false
    @Published public private(set) var address: URL?
    @Published public private(set) var loadingFailed = false
    /// YouTube以外のページを、ふだんのブラウザで開く
    public var openOutside: (URL) -> Void = { _ in }

    private let home: URL
    private var watching: Set<AnyCancellable> = []

    public init(home: URL) {
        self.home = home
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        // ほかの窓に隠れている間も止めない。既定では、macOS 15で映像が止まる
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.userContentController.addUserScript(WKUserScript(
            source: String(decoding: PackageResources.page_js, as: UTF8.self),
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        #if os(macOS)
        // 表示の仕組みはSafariと同じ。版の番号が無いと、古いブラウザとみなされて画面が崩れる
        let safari = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String
        configuration.applicationNameForUserAgent = "Version/\(safari ?? "18.0") Safari/605.1.15"
        #else
        configuration.allowsInlineMediaPlayback = true
        #endif
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 700), configuration: configuration)
        super.init()
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.publisher(for: \.canGoBack).sink { [weak self] in self?.canGoBack = $0 }.store(in: &watching)
        webView.publisher(for: \.canGoForward).sink { [weak self] in self?.canGoForward = $0 }.store(in: &watching)
        webView.publisher(for: \.url).sink { [weak self] in self?.address = $0 }.store(in: &watching)
    }

    public func open(_ url: URL) {
        loadingFailed = false
        webView.load(URLRequest(url: url))
    }

    public func openHome() { open(home) }

    public func reload() {
        if loadingFailed || webView.url == nil { open(address ?? home) } else { webView.reload() }
    }

    // MARK: 再生プレーヤー (page.js)

    /// 開いている動画。動画のページでないか、まだ読み込めていなければnil
    public func video() async -> Video? {
        guard let video: Video = await ask("video()"), VideoLink.isID(video.id) else { return nil }
        return video
    }

    struct Captions: Decodable {
        var status: Int
        var text: String
    }

    func captions(of video: String, track: String, translatedTo language: String?) async -> Captions? {
        await ask("captions(video, track, language)",
                  ["video": video, "track": track, "language": language.map { $0 as Any } ?? NSNull()])
    }

    public func state() async -> VideoState? { await ask("state()") }
    public func takeOver() async { await tell("take()") }
    public func release() async { await tell("release()") }
    public func setRate(_ rate: Double) async { await tell("setRate(value)", ["value": rate]) }
    public func setPlaying(_ playing: Bool) async { await tell("setPlaying(value)", ["value": playing]) }
    public func seek(to time: Double) async { await tell("seek(value)", ["value": time]) }

    private func ask<Answer: Decodable>(_ call: String, _ arguments: [String: Any] = [:]) async -> Answer? {
        let script = "return JSON.stringify(await window.koekae?.\(call))"
        guard let text = try? await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page) as? String
        else { return nil }
        return try? JSONDecoder().decode(Answer.self, from: Data(text.utf8))
    }

    private func tell(_ call: String, _ arguments: [String: Any] = [:]) async {
        _ = try? await webView.callAsyncJavaScript("window.koekae?.\(call)", arguments: arguments, contentWorld: .page)
    }
}

extension WebStage: WKNavigationDelegate, WKUIDelegate {
    /// YouTubeとログインの画面だけをこの中で開く。
    private func belongsHere(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return url.scheme == "about" }
        // 概要欄のリンクは、YouTubeの案内ページを通って外へ出る
        if VideoLink.isYouTube(host: host) { return url.path != "/redirect" }
        return host == "youtu.be" || host == home.host || host == "accounts.google.com" || host == "consent.google.com"
    }

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame == true else { return .allow }
        if belongsHere(url) { return .allow }
        openOutside(url)
        return .cancel
    }

    /// 新しいタブで開くリンク
    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                        for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if belongsHere(url) { open(url) } else { openOutside(url) }
        }
        return nil
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { loadingFailed = false }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // 別のページへ移ったための中断は、失敗ではない
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code != NSURLErrorCancelled { loadingFailed = true }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}
