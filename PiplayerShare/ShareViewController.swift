import UIKit
import UniformTypeIdentifiers

/// 写真アプリの共有シート →「Piplayer」→ 動画を受け箱へコピーして本体アプリを開く
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let spinner = UIActivityIndicatorView(style: .large)
        spinner.startAnimating()
        label.text = "Piplayer に読み込み中…"
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true

        guard let provider = movieProvider() else { return finish() }

        provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { [weak self] url, error in
            // url の一時ファイルはこのブロックを抜けると消えるので、ここでコピーする
            var ok = false
            if let url { ok = (try? Inbox.store(url)) != nil }

            DispatchQueue.main.async {
                guard let self else { return }
                if ok {
                    self.openHostApp()
                    self.finish()
                } else {
                    self.label.text = "読み込めませんでした\n\(error?.localizedDescription ?? "")"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.finish() }
                }
            }
        }
    }

    private func movieProvider() -> NSItemProvider? {
        (extensionContext?.inputItems as? [NSExtensionItem])?
            .flatMap { $0.attachments ?? [] }
            .first { $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) }
    }

    /// レスポンダチェーンを辿って本体アプリを開く(公式APIではない回避策)。
    /// 失敗しても、本体アプリを手動で開けば受け箱の動画が自動再生されます。
    private func openHostApp() {
        guard let url = URL(string: "piplayer://play") else { return }
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication {
                app.open(url)
                return
            }
            responder = r.next
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
