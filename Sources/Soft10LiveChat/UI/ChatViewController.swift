#if canImport(UIKit)
import UIKit
import WebKit

/// Weak proxy so the WKUserContentController does not retain the view controller.
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// The full screen chat: a WKWebView showing the embed page, wired to the JS bridge.
///
/// Present it with `Soft10LiveChat.present(from:)` (UIKit) or the SwiftUI wrapper.
final class ChatViewController: UIViewController, ChatSurface {
    static let handlerName = "soft10LiveChat"
    static let readyTimeout: TimeInterval = 15

    private let core: Soft10LiveChatCore
    private let prefillMessage: String?
    private var webView: WKWebView!
    private var bridge: BridgeSession!
    private var readyTimer: Timer?
    private var errorOverlay: UIView?
    private var registered = false
    private var screenVisible = true
    private var pendingPrefill: String?
    private var lastInsets: BridgeInsets = .zero

    /// Set by the SwiftUI wrapper; UIKit presentation dismisses the controller itself.
    var onDismissRequest: (() -> Void)?

    init(core: Soft10LiveChatCore = .shared, prefillMessage: String? = nil) {
        self.core = core
        self.prefillMessage = prefillMessage
        self.pendingPrefill = prefillMessage
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white

        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(ScriptMessageProxy(target: self), name: Self.handlerName)
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.applicationNameForUserAgent = SDKInfo.userAgent

        let web = WKWebView(frame: .zero, configuration: configuration)
        web.translatesAutoresizingMaskIntoConstraints = false
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .white
        web.scrollView.backgroundColor = .white
        // Edge to edge: the page pads itself with the insets we send (and viewport-fit=cover).
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.allowsLinkPreview = false
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        webView = web

        bridge = BridgeSession(
            initProvider: { [weak self] in
                guard let self = self else { return InitPayload(credential: .none, language: nil, visible: true, insets: nil, prefillMessage: nil, debug: false) }
                let payload = self.core.makeInitPayload(
                    visible: self.screenVisible && self.core.isAppActive,
                    insets: self.currentInsets(),
                    prefill: self.pendingPrefill
                )
                self.pendingPrefill = nil
                return payload
            },
            evaluate: { [weak self] script in
                self?.webView.evaluateJavaScript(script, completionHandler: nil)
            },
            onEvent: { [weak self] event in self?.handle(event) },
            onUnsupportedVersion: { [weak self] version in self?.core.handleUnsupportedVersion(version) }
        )
        loadPage()
    }

    override var prefersStatusBarHidden: Bool { false }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        screenVisible = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !registered {
            registered = true
            core.surfaceDidAppear(self)
        }
        bridge.send(.visibility(core.isAppActive))
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // A file picker presented by the web view covers us but we are still the chat.
        if presentedViewController == nil { screenVisible = false }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard presentedViewController == nil, registered else { return }
        registered = false
        bridge.send(.visibility(false))
        core.surfaceDidDisappear(self)
        teardown()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard bridge != nil else { return }
        bridge.send(.setInsets(currentInsets()))
    }

    private func currentInsets() -> BridgeInsets {
        let inset = view.safeAreaInsets
        lastInsets = BridgeInsets(top: Double(inset.top), right: Double(inset.right), bottom: Double(inset.bottom), left: Double(inset.left))
        return lastInsets
    }

    private func teardown() {
        readyTimer?.invalidate()
        readyTimer = nil
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
    }

    // MARK: - Loading

    private func loadPage() {
        removeErrorOverlay()
        guard let url = core.embedURL() else {
            core.reportNotConfigured()
            closeChat()
            return
        }
        bridge.pageDidStartLoading()
        webView.load(URLRequest(url: url))
        startReadyTimer()
    }

    private func startReadyTimer() {
        readyTimer?.invalidate()
        readyTimer = Timer.scheduledTimer(withTimeInterval: Self.readyTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.pageFailedToLoad() }
        }
    }

    private func pageFailedToLoad() {
        readyTimer?.invalidate()
        readyTimer = nil
        core.reportPageTimeout()
        showErrorOverlay()
    }

    // MARK: - ChatSurface

    nonisolated func reloadPage() {
        Task { @MainActor [weak self] in
            guard let self = self, self.isViewLoaded else { return }
            self.loadPage()
        }
    }

    nonisolated func sendBridge(_ message: BridgeOutbound) {
        Task { @MainActor [weak self] in
            guard let self = self, self.isViewLoaded else { return }
            self.bridge.send(message)
        }
    }

    nonisolated func dismissChat() {
        Task { @MainActor [weak self] in self?.closeChat() }
    }

    private func closeChat() {
        if let handler = onDismissRequest {
            handler()
        } else if presentingViewController != nil {
            dismiss(animated: true)
        }
    }

    // MARK: - Bridge events

    private func handle(_ event: BridgeInbound) {
        switch event {
        case .ready:
            readyTimer?.invalidate()
            readyTimer = nil
            removeErrorOverlay()
        case .openURL(let raw):
            openExternally(ExternalURL.parse(raw))
        default:
            break
        }
        core.handleBridge(event)
    }

    private func openExternally(_ url: URL?) {
        guard let url = url, ExternalURL.canOpen(url) else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    // MARK: - Error overlay

    private func showErrorOverlay() {
        guard errorOverlay == nil else { return }
        let strings = ChatStrings.forLanguage(core.effectiveLanguage)

        let overlay = UIView()
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.backgroundColor = .white

        let label = UILabel()
        label.text = strings.loadFailed
        label.textAlignment = .center
        label.numberOfLines = 0
        label.textColor = .darkGray
        label.font = .preferredFont(forTextStyle: .body)

        let retry = UIButton(type: .system)
        retry.setTitle(strings.retry, for: .normal)
        retry.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        let close = UIButton(type: .system)
        close.setTitle(strings.close, for: .normal)
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [label, retry, close])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(stack)
        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -32),
        ])
        errorOverlay = overlay
    }

    private func removeErrorOverlay() {
        errorOverlay?.removeFromSuperview()
        errorOverlay = nil
    }

    @objc private func retryTapped() { loadPage() }
    @objc private func closeTapped() { closeChat() }
}

// MARK: - WKScriptMessageHandler

extension ChatViewController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only our own page, in the main frame, may talk to the bridge.
        guard message.name == Self.handlerName,
              message.frameInfo.isMainFrame,
              let base = core.configuration?.baseURL else { return }
        let origin = message.frameInfo.securityOrigin
        guard OriginPolicy.sameOrigin(scheme: origin.protocol, host: origin.host, port: origin.port, base: base) else {
            core.logger.log("bridge message from foreign origin ignored")
            return
        }
        guard let body = message.body as? String else { return }
        bridge.receive(raw: body)
    }
}

// MARK: - WKNavigationDelegate

extension ChatViewController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let base = core.configuration?.baseURL else {
            decisionHandler(.cancel)
            return
        }
        switch NavigationPolicy.decide(url: navigationAction.request.url, baseURL: base) {
        case .allow:
            decisionHandler(.allow)
        case .openExternally:
            // A sub frame never opens the system browser by itself; only the user's main navigation does.
            if navigationAction.targetFrame?.isMainFrame != false { openExternally(navigationAction.request.url) }
            decisionHandler(.cancel)
        case .block:
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        // The page will send `ready` again, and `init` has to follow.
        bridge.pageDidStartLoading()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        pageFailedToLoad()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        pageFailedToLoad()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        core.logger.log("web content process terminated, reloading")
        loadPage()
    }
}

// MARK: - WKUIDelegate

extension ChatViewController: WKUIDelegate {
    /// `window.open` and `target=_blank` never create a second web view: the system opens the URL.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        openExternally(navigationAction.request.url)
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let strings = ChatStrings.forLanguage(core.effectiveLanguage)
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: strings.ok, style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let strings = ChatStrings.forLanguage(core.effectiveLanguage)
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: strings.ok, style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }
}
#endif
