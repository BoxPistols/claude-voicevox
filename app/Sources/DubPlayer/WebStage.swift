import Combine
import DubKit
import Foundation
#if os(iOS)
import UIKit
#endif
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
/// 広告も画面の作りもそのままにして、音の大きさ、速さ、再生位置だけを動かす。
@MainActor public final class WebStage: NSObject, ObservableObject, VideoStage {
    public let webView: WKWebView
    @Published public private(set) var canGoBack = false
    @Published public private(set) var canGoForward = false
    @Published public private(set) var address: URL?
    /// ページを開けなかった理由。開けていればnil
    @Published public private(set) var loadingProblem: String?
    public var loadingFailed: Bool { loadingProblem != nil }
    /// 開けなかったページ。addressは、前に開いたページへ戻っている
    private var failedPage: URL?
    /// ページを読み込んでいる間の、進み具合 (0〜1)
    @Published public private(set) var progress: Double?
    /// YouTube以外のページを、ふだんのブラウザで開く
    public var openOutside: (URL) -> Void = { _ in }
    /// 「この声で聴く」が入っているか。入っていれば、開いた動画の元の音を、鳴り始める前に消す
    public var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            prepareNextPage()
            Task { await tell("setOn(value)", ["value": isOn]) }
        }
    }

    private let home: URL
    private var watching: Set<AnyCancellable> = []

    public init(home: URL) {
        self.home = home
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // ほかの窓に隠れている間も、ページの処理を遅らされないようにする
        configuration.preferences.inactiveSchedulingPolicy = .none
        // 表示の仕組みはSafariと同じ。版の番号が無いと、古いブラウザとみなされて画面が崩れる
        #if os(macOS)
        let safari = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String
        configuration.applicationNameForUserAgent = "Version/\(safari ?? "18.0") Safari/605.1.15"
        configuration.preferences.isElementFullscreenEnabled = true
        let size = CGSize(width: 1024, height: 700)
        #else
        configuration.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Mobile/15E148 Safari/604.1"
        configuration.allowsInlineMediaPlayback = true
        let size = CGSize(width: 390, height: 700)
        #endif
        webView = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        super.init()
        #if os(iOS)
        webView.isInspectable = true // うまく動かないときに、MacのSafariで調べられるようにする
        #endif
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        prepareNextPage()
        webView.publisher(for: \.canGoBack).sink { [weak self] in self?.canGoBack = $0 }.store(in: &watching)
        webView.publisher(for: \.canGoForward).sink { [weak self] in self?.canGoForward = $0 }.store(in: &watching)
        webView.publisher(for: \.url).sink { [weak self] in self?.address = $0 }.store(in: &watching)
        webView.publisher(for: \.isLoading).combineLatest(webView.publisher(for: \.estimatedProgress)).removeDuplicates { $0 == $1 }
            .sink { [weak self] isLoading, progress in self?.progress = isLoading ? progress : nil }.store(in: &watching)
    }

    public func open(_ url: URL) {
        loadingProblem = nil
        webView.load(URLRequest(url: url))
    }

    public func openHome() { open(home) }

    /// 動画のページを、最初のページと同じサイト (iPhoneではm.youtube.com) で開く。
    public func open(_ link: VideoLink) {
        var parts = URLComponents(url: link.url, resolvingAgainstBaseURL: false)!
        (parts.scheme, parts.host, parts.port) = (home.scheme, home.host, home.port)
        open(parts.url!)
    }

    public func reload() {
        if loadingFailed || webView.url == nil { open(failedPage ?? address ?? home) } else { webView.reload() }
    }

    /// 開けなかったページがあれば、開き直す。つながるようになったと思われるときに呼ぶ
    public func reopenIfFailed() { if loadingFailed { reload() } }

    // MARK: 再生プレーヤー (page.js)

    /// 次に読み込むページに、始めから入れておくもの。
    private func prepareNextPage() {
        let content = webView.configuration.userContentController
        content.removeAllUserScripts()
        for source in [String(decoding: PackageResources.page_js, as: UTF8.self), "koekae.setOn(\(isOn))"] {
            content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
    }

    /// 開いている動画。動画のページでないか、まだ読み込めていなければnil
    public func video() async -> Video? {
        guard let video: Video = await ask("video()"), VideoLink.isID(video.id) else { return nil }
        return video
    }

    struct Captions: Decodable {
        var status: Int
        var text: String
        /// どうやって取ったか
        var note: String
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
        guard let host = url.host?.lowercased() else { return true } // about:blankなど
        // 概要欄のリンクは、YouTubeの案内ページを通って外へ出る
        if VideoLink.isYouTube(host: host) { return url.path != "/redirect" }
        return host == "youtu.be" || host == home.host || host == "accounts.google.com" || host == "consent.google.com"
    }

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame == true else { return .allow }
        // 「アプリで開く」はYouTubeアプリへ移るリンク (vnd.youtube:など)。開かずに、ここで見続ける
        guard ["https", "http", "about"].contains(url.scheme?.lowercased()) else { return .cancel }
        guard belongsHere(url) else {
            openOutside(url)
            return .cancel
        }
        #if os(iOS)
        // そのまま許すと、YouTubeアプリが入っているiPhoneでは、リンクを押したときにそちらへ移る。
        // 移らずに開くための値に名前は無く、WebKitは「許す」に2を足した数で受け取る
        return WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
        #else
        return .allow
        #endif
    }

    /// 新しいタブで開くリンク
    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                        for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if belongsHere(url) { open(url) } else { openOutside(url) }
        }
        return nil
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { loadingProblem = nil }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // 別のページへ移ったための中断は、失敗ではない
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code != NSURLErrorCancelled {
            failedPage = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL
            loadingProblem = error.localizedDescription
        }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}
