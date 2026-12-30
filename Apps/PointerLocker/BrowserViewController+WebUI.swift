import UIKit
import WebKit

/// Popups, JavaScript dialogs and microphone permission.
extension BrowserViewController: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        // A plain link with target=_blank is navigation, not a sign-in popup:
        // open it in this view rather than a sheet. Scripted window.open()
        // calls (sign-in) keep the popup, since they talk back via window.opener.
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            showCloseTab(returningTo: webView.backForwardList.currentItem)
            webView.load(navigationAction.request)
            return nil
        }
        // Sign-in flows open popups and talk back via window.opener, so they
        // need a real child web view built from the supplied configuration.
        let popup = PopupViewController(configuration: configuration, userAgent: webView.customUserAgent)
        popup.onOpenInBrowser = { [weak self] url in self?.loadPage(url) }
        present(UINavigationController(rootViewController: popup), animated: true)
        return popup.webView
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: Self.dialogTitle(frame), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        presentDialog(alert, orElse: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: Self.dialogTitle(frame), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        presentDialog(alert, orElse: { completionHandler(false) })
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: Self.dialogTitle(frame), message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        var answered = false
        let answer: (String?) -> Void = { text in
            guard !answered else { return }
            answered = true
            completionHandler(text)
        }
        // Return on the keyboard does what OK does.
        alert.textFields?.first?.addAction(UIAction { [weak alert] _ in
            let text = alert?.textFields?.first?.text ?? ""
            alert?.dismiss(animated: true) { answer(text) }
        }, for: .primaryActionTriggered)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            answer(alert.textFields?.first?.text ?? "")
        })
        presentDialog(alert, orElse: { answer(nil) })
    }

    /// Answer microphone requests from the saved setting, so WebKit doesn't ask
    /// on every page load. "Ask" shows one prompt and remembers the answer.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard type == .microphone else { return decisionHandler(.prompt) }
        switch Settings.microphone {
        case .allow: decisionHandler(.grant)
        case .deny: decisionHandler(.deny)
        case .ask:
            if let known = Settings.microphoneAnswer(for: origin.host) {
                return decisionHandler(known ? .grant : .deny)
            }
            let alert = UIAlertController(
                title: "Allow \(origin.host) to use the microphone?",
                message: "For voice chat in games. Your answer is remembered for this site. Change it in ⋯ ▸ Settings… ▸ Microphone.",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Don't Allow", style: .cancel) { _ in
                Settings.setMicrophoneAnswer(false, for: origin.host)
                decisionHandler(.deny)
            })
            alert.addAction(UIAlertAction(title: "Allow", style: .default) { _ in
                Settings.setMicrophoneAnswer(true, for: origin.host)
                decisionHandler(.grant)
            })
            presentDialog(alert, orElse: { decisionHandler(.prompt) })
        }
    }

    /// Names the site, so a page's dialog isn't mistaken for the app's.
    private static func dialogTitle(_ frame: WKFrameInfo) -> String? {
        let host = frame.securityOrigin.host
        return host.isEmpty ? nil : host
    }

    /// Dialogs need the pointer back; if something is already presented, give
    /// the page its default answer instead of stacking alerts.
    private func presentDialog(_ alert: UIAlertController, orElse fallback: @escaping () -> Void) {
        forceUnlock()
        let host = presentedViewController ?? self
        guard host.presentedViewController == nil else { return fallback() }
        host.present(alert, animated: true)
    }
}
