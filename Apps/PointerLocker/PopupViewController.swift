import UIKit
import WebKit

/// Hosts a `window.open()` popup (e.g. NVIDIA / Microsoft / Google sign-in).
/// WebKit requires the returned web view to use the configuration it passed us.
final class PopupViewController: UIViewController, WKUIDelegate {
    let webView: WKWebView
    /// Messages about this popup's page, shown over it rather than behind it.
    let toast = ToastView()
    /// Loads the popup's current page in the main browser and closes the popup.
    var onOpenInBrowser: ((URL) -> Void)?

    init(configuration: WKWebViewConfiguration, userAgent: String?) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = userAgent
        webView.isInspectable = true
        super.init(nibName: nil, bundle: nil)
        webView.uiDelegate = self
        modalPresentationStyle = .pageSheet
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        view = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        toast.install(in: view)
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        // A plain link that opened here (not a sign-in) can move to the main view or Safari.
        let inBrowser = UIAction(title: "Open in Mouselook", image: UIImage(systemName: "arrow.up.left.square")) { [weak self] _ in
            guard let self, let url = self.currentWebURL else { return }
            self.dismiss(animated: true) { self.onOpenInBrowser?(url) }
        }
        let inSafari = UIAction(title: "Open in Safari", image: UIImage(systemName: "safari")) { [weak self] _ in
            guard let url = self?.currentWebURL else { return }
            UIApplication.shared.open(url)
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Open", image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [inBrowser, inSafari]))
        titleObservation = webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
            self?.title = webView.title
        }
    }

    /// The popup's page, once it has one worth opening elsewhere.
    private var currentWebURL: URL? {
        guard let url = webView.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private var titleObservation: NSKeyValueObservation?

    func webViewDidClose(_ webView: WKWebView) {
        dismiss(animated: true)
    }

    // Nested popups: load in place rather than stacking sheets.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        webView.load(navigationAction.request)
        return nil
    }
}
