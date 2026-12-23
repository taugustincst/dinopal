import UIKit
import WebKit

/// One full-screen web view playing the game from the files inside the app.
final class GameViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private(set) var webView: WKWebView!
    let files = GameFiles()
    private(set) var store: Store?
    private(set) var ready = false
    /// Script errors the page has thrown. Tests expect none.
    private(set) var scriptErrors: [String] = []

    private let config = GameConfig.shared
    private let saves: SaveMirror
    private let dataStore: WKWebsiteDataStore

    init(saves: SaveMirror = SaveMirror(), dataStore: WKWebsiteDataStore = .default()) {
        self.saves = saves
        self.dataStore = dataStore
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredStatusBarStyle: UIStatusBarStyle { config.darkBackground ? .lightContent : .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = config.backgroundColor
        UIApplication.shared.isIdleTimerDisabled = config.keepAwake

        let web = WKWebViewConfiguration()
        web.websiteDataStore = dataStore
        web.setURLSchemeHandler(files, forURLScheme: GameFiles.scheme)
        web.allowsInlineMediaPlayback = true
        web.mediaTypesRequiringUserActionForPlayback = []
        web.dataDetectorTypes = []
        web.userContentController.add(WeakHandler(self), name: "native")
        web.userContentController.addUserScript(
            WKUserScript(source: bridgeScript(), injectionTime: .atDocumentStart, forMainFrameOnly: true))

        webView = WKWebView(frame: view.bounds, configuration: web)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = config.backgroundColor
        webView.scrollView.backgroundColor = config.backgroundColor
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsLinkPreview = false
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif

        view.addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        let edges = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate(config.edgeToEdge ? [
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ] : [
            webView.topAnchor.constraint(equalTo: edges.topAnchor),
            webView.bottomAnchor.constraint(equalTo: edges.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: edges.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: edges.trailingAnchor)
        ])

        if let sold = config.store {
            store = Store(sold, webView: webView)
        }
        webView.load(URLRequest(url: GameFiles.start))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitPad()
    }

    /// Lays the page out as if an iPad were 720 points wide, and shows it that much larger,
    /// so one phone-width column fills the screen.
    private func fitPad() {
        guard config.enlargeOnPad, traitCollection.userInterfaceIdiom == .pad, webView.bounds.width > 0 else { return }
        let scale = min(max(webView.bounds.width / 720, 1), 1.6)
        webView.evaluateJavaScript("window.__iosFit && window.__iosFit(\(webView.bounds.width / scale), \(scale))")
    }

    /// Asks the page for its saves right now (the app is leaving the screen).
    func saveNow() {
        webView?.evaluateJavaScript("window.__iosSaveNow && window.__iosSaveNow()")
    }

    private func bridgeScript() -> String {
        guard let url = Bundle.main.url(forResource: "bridge", withExtension: "js"),
              let bridge = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("bridge.js is missing from the app")
        }
        let setup: [String: Any] = [
            "saves": saves.read() ?? NSNull(),
            "bridge": config.store?.bridge ?? NSNull(),
            "audio": config.audio
        ]
        return "window.__iosSetup=" + Self.js(setup) + ";\n" + bridge
    }

    /// A value as a JavaScript literal.
    static func js(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Messages from bridge.js

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let op = body["op"] as? String else { return }
        switch op {
        case "save":
            if let data = body["data"] as? String { saves.write(data) }
        case "error":
            let text = body["text"] as? String ?? "unknown"
            scriptErrors.append(text)
            print("GAME_SCRIPT_ERROR \(text)")
        case "haptic":
            let long = (body["ms"] as? Double ?? 0) > 30
            UIImpactFeedbackGenerator(style: long ? .medium : .light).impactOccurred()
        case "copy":
            UIPasteboard.general.string = body["text"] as? String
        case "share":
            share([body["text"] as? String ?? ""])
        case "file":
            if let name = body["name"] as? String, let base64 = body["data"] as? String,
               let data = Data(base64Encoded: base64) { shareFile(name, data) }
        case "store":
            store?.handle(body)
        default:
            break
        }
    }

    private func shareFile(_ name: String, _ data: Data) {
        let safe = (name as NSString).lastPathComponent
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(safe.isEmpty ? "file" : safe)
        do {
            try data.write(to: file, options: .atomic)
            share([file])
        } catch {
            print("GAME_FILE_ERROR \(error)")
        }
    }

    private func share(_ items: [Any]) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 40, width: 1, height: 1)
        present(sheet, animated: true)
    }

    // MARK: Navigation: the game never leaves its own files

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url.scheme == GameFiles.scheme || url.scheme == "about" || url.scheme == "blob" {
            return decisionHandler(.allow)
        }
        if action.navigationType == .linkActivated { UIApplication.shared.open(url) }
        decisionHandler(.cancel)
    }

    /// A link that asks for a new window opens in the phone's own app for it.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if url.scheme == GameFiles.scheme { webView.load(action.request) } else { UIApplication.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        fitPad()
        webView.evaluateJavaScript("document.querySelectorAll('body *').length") { [weak self] count, _ in
            self?.ready = true
            print("GAME_READY elements=\(count ?? 0)")
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        print("GAME_LOAD_ERROR \(error)")
    }

    /// iOS can end a web view's process to reclaim memory. Start the page again rather than show a blank screen.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.load(URLRequest(url: GameFiles.start))
    }

    // MARK: alert, confirm and prompt, which a web view does not show by itself

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let box = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        box.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        ask(box, otherwise: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let box = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        box.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        box.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        ask(box, otherwise: { completionHandler(false) })
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let box = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        box.addTextField { $0.text = defaultText }
        box.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        box.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(box.textFields?.first?.text ?? "") })
        ask(box, otherwise: { completionHandler(nil) })
    }

    /// The page waits for its answer, so it always gets one, even when no box can be shown.
    private func ask(_ box: UIAlertController, otherwise: () -> Void) {
        guard view.window != nil, presentedViewController == nil else { return otherwise() }
        present(box, animated: true)
    }
}

/// WKUserContentController keeps its handlers alive; this keeps it from keeping the screen alive too.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
