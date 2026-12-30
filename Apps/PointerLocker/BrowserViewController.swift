import Network
import SwiftUI
import UIKit
import WebKit

/// Full-screen WKWebView that gives pages a working Pointer Lock API.
///
/// Lock flow:
///  1. Page calls `element.requestPointerLock()` → polyfill posts `{type: "lock"}`.
///  2. We flip `prefersPointerLocked` (UIKit hides and freezes the system
///     pointer) and activate MouseBridge (raw GCMouse deltas → page).
///  3. Hold Escape, ⌘., three-finger tap (not in games), navigation or leaving full screen
///     → page gets `pointerlockchange` and we release.
///  4. Leaving the foreground (app switch, Control Center, a system alert)
///     only pauses input; the lock comes back with the app.
///
/// The menu lives in +Menu, popups/dialogs/permissions in +WebUI.
final class BrowserViewController: UIViewController {
    private(set) var webView: WKWebView!
    /// Set by RootViewController; Settings uses it to switch services.
    weak var root: RootViewController?
    let bridge = MouseBridge()
    let menuButton = UIButton(type: .system)
    /// Shown after a new-tab link replaced the page: closes that "tab" by
    /// going back to the page it was opened from.
    let closeTabButton = UIButton(type: .system)
    var newTabOrigin: WKBackForwardListItem?
    private let toast = ToastView()
    private let statusOverlay = StatusOverlayView()
    private let loadingView = LoadingView()
    private var crashGuard = CrashLoopGuard()
    private var loadFailure: LoadFailure?
    private let network = NWPathMonitor()
    private var hudFeeder: DebugHUDFeeder!
    #if DEBUG
    private var debugBridge: DebugBridge?
    #endif

    /// Browser identity and overlay settings when the Settings sheet opened;
    /// nil while it's closed.
    private var settingsBefore: (identity: Bool, hud: Bool)?
    /// Which pointer lock held the last lock: "native" (WebKit's) or "polyfill".
    private(set) var lastLockMode: String?
    private var pageObservation: NSKeyValueObservation?
    private lazy var health = HealthMonitor(log: .shared) { [weak self] message in self?.toast.show(message) }

    private var pageWantsLock = false
    private var systemLocked = false
    /// The page held the lock when the scene went inactive; cleared when it's
    /// active again (or the user releases the lock).
    private var lockSuspended = false
    /// The page wants the mouse but the window isn't full screen. The lock is
    /// taken again when the window grows back (see windowSizeChanged).
    private var waitingForFullScreen = false
    private var lastUnlock: Date?
    private var observers: [NSObjectProtocol] = []

    override var prefersPointerLocked: Bool { pageWantsLock }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var prefersStatusBarHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { pageWantsLock ? .all : [] }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        network.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        webView = WebViewFactory.makeWebView(messageHandler: self)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        bridge.sensitivity = Float(Settings.sensitivity)
        bridge.invertY = Settings.invertY
        bridge.send = { [weak self] script, completion in
            guard let webView = self?.webView else { return completion() }
            webView.evaluateJavaScript(script) { _, _ in completion() }
        }

        hudFeeder = DebugHUDFeeder(webView: webView, bridge: bridge) { [weak self] in
            (self?.pageWantsLock ?? false, self?.isSystemPointerLocked ?? false)
        }
        hudFeeder.update()

        loadingView.frame = view.bounds
        loadingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(loadingView)
        statusOverlay.frame = view.bounds
        statusOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(statusOverlay)
        setUpMenuButton() // above the overlay, so Back/Home stay reachable
        setUpCloseTabButton()
        toast.install(in: view)
        watchNetwork()
        setUpUnlockGesture()
        observeSystemState()

        #if DEBUG
        debugBridge = DebugBridge(webView: webView)
        debugBridge?.start()
        if ScreenshotScene.current == .settings {
            for check in ServiceProfile.current.allHealthChecks {
                health.receive(check: check.rawValue, result: "ok", code: "screenshot",
                               host: Settings.homeURL.host ?? "", locked: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.showSettings() }
        }
        #endif

        // Remember where the user is, including in-page navigation (Figma
        // opens files without a page load), so switching back reopens it.
        pageObservation = webView.observe(\.url, options: [.new]) { webView, _ in
            if let url = webView.url { Settings.rememberPage(url, for: .current) }
        }
        loadPage(Settings.startPage)
        loadingView.show(serviceName: ServiceProfile.current.name) { [weak self] in
            guard let self else { return }
            if self.webView.url == nil { self.loadPage(Settings.startPage) } else { self.webView.reload() }
        }
        // "Any website" starts empty: ask where to go.
        if ServiceProfile.current.id == ServiceProfile.generic.id, Settings.homeURL.absoluteString == "about:blank" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.promptForURL() }
        }
    }

    /// Loads a page; the bundled demo is a file the web view must be allowed to read.
    func loadPage(_ url: URL) {
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    /// Rebuild scripts and user agent after a settings change, then reload.
    func applySettingsAndReload() {
        WebViewFactory.installUserScripts(in: webView.configuration.userContentController)
        WebViewFactory.applyIdentity(to: webView)
        hudFeeder.update()
        webView.reload()
    }

    /// ⋯ ▸ Settings…
    func showSettings() {
        settingsBefore = (identity: Settings.useServiceIdentity, hud: Settings.debugHUD)
        let view = SettingsView(
            service: .current,
            onSwitchService: { [weak self] in self?.closeSettings { self?.root?.switchService() } },
            onShowSetupGuide: { [weak self] in self?.closeSettings { self?.root?.showSetupGuide() } },
            onClose: { [weak self] in self?.closeSettings() },
            checks: health.rows(for: ServiceProfile.current.allHealthChecks),
            onCopyDiagnostics: { [weak self] in self?.copyDiagnostics() }
        )
        let controller = UIHostingController(rootView: view)
        controller.modalPresentationStyle = .formSheet
        controller.overrideUserInterfaceStyle = .dark // the sheet's chrome too, not just the SwiftUI content
        controller.presentationController?.delegate = self
        forceUnlock()
        present(controller, animated: true)
    }

    private func copyDiagnostics() {
        let info = Bundle.main.infoDictionary ?? [:]
        let app = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        let webKit = Bundle(for: WKWebView.self).infoDictionary?["CFBundleVersion"] as? String ?? "?"
        UIPasteboard.general.string = DiagnosticsReport.text(
            appVersion: app, osVersion: UIDevice.current.systemVersion, webKitVersion: webKit,
            service: .current, identity: WebViewFactory.identity, lockMode: lastLockMode,
            rows: health.rows(for: ServiceProfile.current.allHealthChecks),
            entries: DiagnosticsLog.shared.entries)
    }

    /// Every way out of Settings applies the changes, then continues.
    private func closeSettings(then next: (() -> Void)? = nil) {
        dismiss(animated: true) { [weak self] in
            self?.applySettingsIfOpen()
            next?()
        }
    }

    /// Sensitivity and inversion apply directly; identity and overlay changes
    /// need a reload.
    fileprivate func applySettingsIfOpen() {
        guard let before = settingsBefore else { return }
        settingsBefore = nil
        bridge.sensitivity = Float(Settings.sensitivity)
        bridge.invertY = Settings.invertY
        if before.identity != Settings.useServiceIdentity || before.hud != Settings.debugHUD {
            applySettingsAndReload()
        }
    }

    /// Which phase the page's session is in (none / queued-loading / playing).
    func sessionPhase(_ completion: @escaping (StreamPhase) -> Void) {
        guard let webView else { return completion(.none) }
        webView.evaluateJavaScript(ServiceProfile.current.sessionPhaseScript) { result, _ in
            completion(StreamPhase(rawValue: result as? Int ?? 0) ?? .none)
        }
    }

    /// Before being replaced (service switch): stop listening to the mouse,
    /// feeding the overlay and polling the debug bridge, and release the lock.
    func tearDown() {
        forceUnlock()
        bridge.invalidate()
        hudFeeder.stop()
        health.resetSession()
        #if DEBUG
        debugBridge?.stop()
        #endif
    }

    // MARK: - Lock state

    private func setPageLock(_ locked: Bool, native: Bool = false) {
        guard locked != pageWantsLock else { return }
        pageWantsLock = locked
        // WebKit's own lock delivers mouse movement itself. While the app is
        // in the background, input waits for resumeLock().
        bridge.isActive = locked && !native && !lockSuspended
        if locked { lastLockMode = native ? "native" : "polyfill" }
        if locked { DiagnosticsLog.shared.record("lock", native ? "native" : "polyfill") } else { health.lockReleased() }
        let host = parent ?? self // the root asks this controller via childViewControllerForPointerLock
        host.setNeedsUpdateOfPrefersPointerLocked()
        host.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        UIView.animate(withDuration: 0.2) { self.menuButton.alpha = locked ? 0 : Self.menuButtonAlpha
            self.closeTabButton.alpha = locked || self.newTabOrigin == nil ? 0 : 1
        }

        if locked {
            focusWebView()
            let sinceUnlock = lastUnlock.map { Date().timeIntervalSince($0) }
            // UIKit only honours pointer lock for a full-screen, frontmost scene.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                guard let self, self.pageWantsLock, !self.isSystemPointerLocked else { return }
                if self.isFullScreen {
                    self.toast.show("The pointer isn't locked, so it can leave the page. Make the app full screen to lock it.")
                } else {
                    self.waitingForFullScreen = true
                    self.toast.show(WindowFit.prompt)
                }
                DiagnosticsLog.shared.record("lock-refused", self.lockRefusalDetail(sinceUnlock: sinceUnlock))
            }
        } else {
            lastUnlock = Date()
            waitingForFullScreen = false
        }
    }

    /// Release from the native side; the page is told via `pointerlockchange`.
    func forceUnlock() {
        lockSuspended = false
        waitingForFullScreen = false
        guard pageWantsLock else { return }
        webView.evaluateJavaScript("window.__pointerLocker&&window.__pointerLocker.forceUnlock()", completionHandler: nil)
        setPageLock(false)
    }

    private func lockRefusalDetail(sinceUnlock: TimeInterval?) -> String {
        let scene = view.window?.windowScene
        return LockRefusal.detail(sceneActive: isSceneActive,
                                  screenCaptured: scene?.traitCollection.sceneCaptureState == .active,
                                  fullScreen: isFullScreen, sinceLastUnlock: sinceUnlock)
    }

    private var isSystemPointerLocked: Bool {
        view.window?.windowScene?.pointerLockState?.isLocked ?? false
    }

    private var isSceneActive: Bool {
        view.window?.windowScene?.activationState == .foregroundActive
    }

    /// Whether the window fills the screen, which iPadOS requires for pointer lock.
    private var isFullScreen: Bool {
        WindowFit.isFullScreen(window: view.window?.bounds.size ?? .zero,
                               screen: view.window?.windowScene?.screen.bounds.size ?? .zero)
    }

    private func observeSystemState() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIPointerLockState.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemLockChanged() }
        })
        observers.append(center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.suspendLock() }
        })
        observers.append(center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resumeLock() }
        })
        // iPadOS suspends the app soon after it leaves the screen, which ends
        // a game stream (docs/background-keep-alive.md has the keep-alive this
        // replaced). Pause media now so nothing is cut off mid-sound.
        observers.append(center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.webView?.pauseAllMediaPlayback() }
        })
    }

    /// iPadOS took the pointer lock away (or gave it back).
    private func systemLockChanged() {
        let nowLocked = isSystemPointerLocked
        defer { systemLocked = nowLocked }
        guard systemLocked, !nowLocked, pageWantsLock, !lockSuspended, isSceneActive else { return }
        // A resized window, Slide Over or Split View: iPadOS gives no lock until
        // the app is full screen again. Pause like a background switch (the page
        // keeps its lock, so no "click to resume" screen), say what to do, and
        // take the lock back when the window grows.
        guard isFullScreen else {
            DiagnosticsLog.shared.record("lock-lost", "not full screen")
            waitingForFullScreen = true
            suspendLock()
            toast.show(WindowFit.prompt)
            return
        }
        // Otherwise it's brief (a banner, an alert): keep the page's lock and
        // ask for the pointer again rather than drop the game to its "click to
        // resume" screen.
        DiagnosticsLog.shared.record("lock-lost", "kept")
        requestSystemLock()
    }

    /// Leaving the foreground used to end the lock. Coming back then showed the
    /// iPadOS pointer until the page was clicked, and that click moved the
    /// game's cursor to wherever the pointer was. Now input pauses (held
    /// buttons and keys are let go) and the lock stays: prefersPointerLocked
    /// is still true, so iPadOS locks the pointer again on return.
    private func suspendLock() {
        guard pageWantsLock, !lockSuspended else { return }
        lockSuspended = true
        bridge.isActive = false
        webView.evaluateJavaScript("window.__pointerLocker&&window.__pointerLocker.suspend()", completionHandler: nil)
    }

    /// Back in the foreground: resume input, and if the page let go of the
    /// lock while away, the polyfill takes it back (its "lock" message
    /// arrives as usual).
    private func resumeLock() {
        guard lockSuspended else { return }
        // Still in a small window: stay paused until it grows back.
        guard !waitingForFullScreen || isFullScreen else { return }
        waitingForFullScreen = false
        lockSuspended = false
        if pageWantsLock { bridge.isActive = lastLockMode == "polyfill" }
        webView.evaluateJavaScript("window.__pointerLocker&&window.__pointerLocker.resume()") { result, _ in
            DiagnosticsLog.shared.record("lock-resume", result as? Bool == true ? "locked" : "unlocked")
        }
        focusWebView()
        requestSystemLock()
    }

    /// The window was resized. Back to full screen, the lock the page still
    /// wants is taken again; no click is needed.
    private func windowSizeChanged() {
        guard waitingForFullScreen, isFullScreen, pageWantsLock else { return }
        DiagnosticsLog.shared.record("lock-regain", "full screen again")
        if lockSuspended {
            resumeLock()
        } else {
            waitingForFullScreen = false
            requestSystemLock()
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.windowSizeChanged() }
    }

    /// Keyboard focus to the page, so it gets its keys and sees its window as
    /// focused. Games stop listening to the mouse when their window blurs.
    private func focusWebView() {
        guard pageWantsLock, presentedViewController == nil else { return }
        webView.becomeFirstResponder()
    }

    /// Ask UIKit to apply prefersPointerLocked again.
    private func requestSystemLock() {
        guard pageWantsLock else { return }
        (parent ?? self).setNeedsUpdateOfPrefersPointerLocked()
    }

    // MARK: - Page recovery

    /// A load failed: say why instead of leaving a blank page. When offline,
    /// retry by itself once the connection is back.
    private func handleLoadError(_ error: Error) {
        guard let failure = LoadFailure(error) else { return }
        setPageLock(false)
        loadingView.hide()
        loadFailure = failure
        let nsError = error as NSError
        DiagnosticsLog.shared.record("load-failure", "\(nsError.domain) \(nsError.code) \(failure.url?.host ?? "")")
        let notice = failure.notice(online: network.currentPath.status == .satisfied)
        statusOverlay.show(symbol: notice.symbol, title: notice.title, message: notice.message,
                           buttonTitle: "Try Again") { [weak self] in self?.retryLoad() }
    }

    private func retryLoad() {
        let url = loadFailure?.url
        loadFailure = nil
        statusOverlay.hide()
        if let url { loadPage(url) } else { webView.reload() }
    }

    private func watchNetwork() {
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            DispatchQueue.main.async {
                guard let self, self.loadFailure?.isOffline == true, !self.statusOverlay.isHidden else { return }
                self.retryLoad()
            }
        }
        network.start(queue: .global(qos: .utility))
    }

    /// The web content process died (a crash, or the system reclaiming
    /// memory). Reload, unless it keeps happening.
    private func handleContentProcessTermination() {
        setPageLock(false)
        switch crashGuard.recordCrash() {
        case .reload:
            toast.show("The page stopped unexpectedly and was reloaded.")
            webView.reload()
        case .giveUp:
            statusOverlay.show(symbol: "exclamationmark.triangle", title: "The page keeps stopping",
                               message: "This can happen when the iPad runs low on memory. Close other apps, then reload.",
                               buttonTitle: "Reload") { [weak self] in
                guard let self else { return }
                self.crashGuard.reset()
                self.statusOverlay.hide()
                self.webView.reload()
            }
        }
    }

    // MARK: - Releasing the mouse

    private func setUpUnlockGesture() {
        // Touches still reach the app while the pointer is locked, so a
        // three-finger tap is an escape hatch for keyboards without Esc.
        let tap = UITapGestureRecognizer(target: self, action: #selector(threeFingerTap))
        tap.numberOfTouchesRequired = 3
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    /// ⌘. releases the mouse, for keyboards without Esc. As a key command it is
    /// handled here, before the page, so the game never sees it.
    override var keyCommands: [UIKeyCommand]? {
        let unlock = UIKeyCommand(title: "Release Mouse", action: #selector(unlockKeyCommand),
                                  input: ".", modifierFlags: .command)
        unlock.wantsPriorityOverSystemBehavior = true
        return [unlock]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // Only while locked; otherwise ⌘. goes to the page as usual.
        if action == #selector(unlockKeyCommand) { return pageWantsLock }
        return super.canPerformAction(action, withSender: sender)
    }

    @objc private func unlockKeyCommand() {
        forceUnlock()
    }

    @objc private func threeFingerTap() {
        guard ServiceProfile.current.releasesOnThreeFingerTap else { return }
        forceUnlock()
    }
}

// MARK: - Page messages

extension BrowserViewController: WKScriptMessageHandler {
    /// Shown when a page asks for a passkey or security key (the polyfill
    /// hides WebAuthn, which WKWebView can't run without Apple's browser
    /// entitlement).
    static let passkeyNotice = "Passkeys and security keys don't work in Mouselook. "
        + "Choose another way to sign in, such as a code from your authenticator app or a prompt on your phone."

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let type = body["type"] as? String
        else { return }
        if let lock = LockMessage(body) {
            if !lock.locked, pageWantsLock, let reason = body["reason"] as? String {
                DiagnosticsLog.shared.record("unlock", reason)
            }
            setPageLock(lock.locked, native: lock.native)
            return
        }
        switch type {
        case "blur-kept":
            // The page lost focus while locked and wasn't told (the polyfill
            // explains why); ask for keyboard focus back if the app is active.
            DiagnosticsLog.shared.record("blur-kept", isSceneActive ? "active" : "inactive")
            if isSceneActive { focusWebView() }
        case "health":
            health.receive(check: body["check"] as? String ?? "", result: body["result"] as? String ?? "",
                           code: body["code"] as? String ?? "", host: webView.url?.host ?? "", locked: pageWantsLock)
        case "webauthn":
            // Sign-in often runs in a popup sheet, which would hide our toast.
            if message.webView !== webView,
               let popup = (presentedViewController as? UINavigationController)?.viewControllers.first as? PopupViewController {
                popup.toast.show(Self.passkeyNotice)
            } else {
                toast.show(Self.passkeyNotice)
            }
        default: break
        }
    }
}

// MARK: - Navigation

extension BrowserViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        // Follows the identity setting, which can change while running.
        preferences.preferredContentMode = WebViewFactory.identity.desktopContentMode ? .desktop : .recommended
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // A new document starts unlocked, and has loaded: nothing to report.
        setPageLock(false)
        loadFailure = nil
        statusOverlay.hide()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadError(error)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // The first page is up: the loading cover goes (it's shown only once).
        loadingView.hide()
        // The new-tab page is gone (the user navigated back past it): no Close.
        if let origin = newTabOrigin, !webView.backForwardList.backList.contains(origin) {
            hideCloseTab()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        handleContentProcessTermination()
    }
}

extension BrowserViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

extension BrowserViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        applySettingsIfOpen()
    }
}
