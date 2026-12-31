import DubKit
import UIKit

/// YouTubeアプリなどの「共有」から、動画を声替えで開く。
final class ShareViewController: UIViewController {
    private let message = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        message.text = "声替えで開いています"
        message.font = .preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.numberOfLines = 0
        message.textAlignment = .center
        let close = UIButton(configuration: .gray(), primaryAction: UIAction(title: "閉じる") { [weak self] _ in self?.finish() })
        let stack = UIStackView(arrangedSubviews: [message, close])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await handOver() }
    }

    private func handOver() async {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        guard let video = await VideoLink.first(in: items.flatMap { $0.attachments ?? [] }) else {
            message.text = "YouTubeの動画のURLが見つかりませんでした"
            return
        }
        if await openApp(video.appLink) { return finish() }
        UIPasteboard.general.url = video.url
        message.text = "動画のURLをコピーしました。\n声替えを開き、右下のメニューの「コピーしたURLを開く」で貼り付けてください"
    }

    /// 共有の画面からアプリを開く正式な方法は、iPhoneには無い。
    /// 画面をたどるとアプリ全体を表すものに届き、それに頼むと開ける。開けない版もあるので、そのときはURLを渡すだけにする。
    private func openApp(_ url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication { return await application.open(url) }
            responder = current.next
        }
        return false
    }

    private func finish() { extensionContext?.completeRequest(returningItems: nil) }
}
